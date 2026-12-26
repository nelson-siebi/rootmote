mod auth;
mod db;
mod tunnel;

use axum::{
    body::Bytes,
    extract::{Path, Query, State, WebSocketUpgrade},
    http::{HeaderMap, StatusCode},
    response::{Html, IntoResponse},
    routing::{delete, get, post, put},
    Json, Router,
};
use clap::Parser;
use db::{AdCampaign, Database, PricingPlan, PromoCode};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use tower_http::cors::{Any, CorsLayer};
use tracing::info;
use tunnel::TunnelRegistry;

const INDEX_HTML: &str = include_str!("../static/index.html");
const ACCOUNT_HTML: &str = include_str!("../static/account.html");
const ADMIN_HTML: &str = include_str!("../static/admin.html");

#[derive(Parser, Debug)]
#[command(
    name = "rootmote-relay",
    version,
    about = "RootMote Commercial Cloud Auth, Admin, Nelsius Pay & Tunnel Server"
)]
struct Args {
    #[arg(long, env = "ROOTMOTE_BIND", default_value = "0.0.0.0:8090")]
    bind: String,

    #[arg(long, env = "ROOTMOTE_DB", default_value = "rootmote.db")]
    db_path: String,

    #[arg(
        long,
        env = "ROOTMOTE_JWT_SECRET",
        default_value = "change-me-in-production-rootmote"
    )]
    jwt_secret: String,

    #[arg(long, env = "ROOTMOTE_ADMIN_EMAIL")]
    admin_email: Option<String>,
}

#[derive(Clone)]
struct AppState {
    db: Database,
    tunnels: TunnelRegistry,
    jwt_secret: String,
    admin_email: Option<String>,
    release_cache: std::sync::Arc<tokio::sync::RwLock<Option<(std::time::Instant, serde_json::Value)>>>,
}

#[derive(Deserialize)]
struct RegisterReq {
    email: String,
    password: String,
    display_name: String,
}

#[derive(Deserialize)]
struct LoginReq {
    email: String,
    password: String,
}

#[derive(Serialize)]
struct AuthRes {
    token: String,
    user: db::UserRecord,
}

#[derive(Serialize)]
struct ErrRes {
    error: String,
}

#[derive(Deserialize)]
struct PcWsQuery {
    token: String,
    device_id: String,
    name: String,
    os: Option<String>,
    email: Option<String>,
    access_pin: Option<String>,
    require_pin: Option<bool>,
    allow_guest: Option<bool>,
}

#[derive(Deserialize)]
struct ClientWsQuery {
    token: String,
}

#[derive(Deserialize)]
struct GuestQuery {
    target: Option<String>,
    pin: Option<String>,
}

#[derive(Deserialize)]
struct UpdateAccessReq {
    access_pin: Option<String>,
    require_pin: Option<bool>,
    allow_guest: Option<bool>,
}

#[derive(Deserialize)]
struct CheckoutReq {
    plan_id: String,
    promo_code: Option<String>,
}

#[derive(Serialize)]
struct CheckoutRes {
    tx_ref: String,
    amount_xof: i64,
    currency: String,
    provider: String,
    checkout_url: String,
    discount_applied: i64,
}

#[derive(Deserialize)]
struct AdminUpdateUserReq {
    plan: Option<String>,
    plan_days: Option<i64>,
    role: Option<String>,
    banned: Option<bool>,
    suspended_days: Option<i64>,
}

#[derive(Deserialize)]
struct AdTrackReq {
    event: String, // "impression" | "click"
}

#[derive(Deserialize)]
struct BroadcastEmailReq {
    audience: String, // "all" | "free" | "pro"
    subject: String,
    body: String,
}

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    tracing_subscriber::fmt()
        .with_env_filter(
            tracing_subscriber::EnvFilter::try_from_default_env()
                .unwrap_or_else(|_| tracing_subscriber::EnvFilter::new("info")),
        )
        .init();

    let args = Args::parse();
    let db = Database::open(&args.db_path)?;
    let state = AppState {
        db,
        tunnels: TunnelRegistry::default(),
        jwt_secret: args.jwt_secret,
        admin_email: args.admin_email,
        release_cache: std::sync::Arc::new(tokio::sync::RwLock::new(None)),
    };

    let app = Router::new()
        // Health & Embedded Web Admin Console (zero extra Node server!)
        .route(
            "/health",
            get(|| async {
                Json(serde_json::json!({ "status": "ok", "service": "rootmote-relay" }))
            }),
        )
        .route("/", get(|| async { Html(INDEX_HTML) }))
        .route("/account", get(|| async { Html(ACCOUNT_HTML) }))
        .route("/admin", get(|| async { Html(ADMIN_HTML) }))
        .route(
            "/robots.txt",
            get(|| async { "User-agent: *\nAllow: /\nDisallow: /admin\nSitemap: /sitemap.xml\n" }),
        )
        .route(
            "/sitemap.xml",
            get(|| async {
                (
                    [(axum::http::header::CONTENT_TYPE, "application/xml; charset=utf-8")],
                    r#"<?xml version="1.0" encoding="UTF-8"?><urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9"><url><loc>/</loc></url><url><loc>/account</loc></url></urlset>"#,
                )
            }),
        )
        // Public config, plans & ads (used by Mobile app & Web for pricing & free-tier ads)
        .route("/api/public/config", get(public_config))
        .route("/api/public/ads", get(public_ads))
        .route("/api/public/ads/:id/track", post(public_track_ad))
        .route("/api/downloads", get(public_downloads))
        .route("/api/plans", get(public_plans))
        // Auth
        .route("/api/auth/register", post(register))
        .route("/api/auth/login", post(login))
        .route("/api/auth/verify-email", post(verify_email))
        .route("/api/auth/resend-code", post(resend_code))
        .route("/api/auth/forgot-password", post(forgot_password))
        .route("/api/auth/reset-password", post(reset_password))
        .route("/api/auth/me", get(me))
        .route("/api/auth/profile", axum::routing::put(update_profile))
        .route("/api/auth/payments", get(my_payments))
        // User devices
        .route("/api/devices", get(list_devices))
        .route("/api/devices/:id", delete(delete_device))
        .route("/api/devices/:id/access", post(update_device_access))
        // Guest access (4-digit code or no code)
        .route("/api/guest/check", get(guest_check))
        // Billing & Nelsius Pay
        .route("/api/billing/checkout", post(billing_checkout))
        .route("/api/billing/verify/:tx_ref", get(billing_verify))
        .route("/api/webhooks/nelsius-pay", post(nelsius_webhook))
        // Admin APIs (protected by role == 'admin')
        .route("/api/admin/overview", get(admin_overview))
        .route("/api/admin/users", get(admin_users))
        .route("/api/admin/users/:id", put(admin_update_user).delete(admin_delete_user))
        .route("/api/admin/ads", get(admin_list_ads).post(admin_upsert_ad))
        .route("/api/admin/ads/:id", delete(admin_delete_ad))
        .route("/api/admin/plans", post(admin_upsert_plan))
        .route("/api/admin/promos", get(admin_list_promos).post(admin_upsert_promo))
        .route("/api/admin/payments", get(admin_list_payments))
        .route("/api/admin/payments/:tx_ref/confirm", post(admin_manual_confirm_payment))
        .route("/api/admin/settings", get(admin_get_settings).put(admin_update_settings))
        .route("/api/admin/emails", get(admin_email_logs))
        .route("/api/admin/emails/broadcast", post(admin_broadcast_email))
        // Internet Binary Tunnels
        .route("/ws/pc", get(ws_pc))
        .route("/ws/client/:device_id", get(ws_client))
        .route("/ws/guest", get(ws_guest))
        .layer(CorsLayer::new().allow_origin(Any).allow_methods(Any).allow_headers(Any))
        .with_state(state);

    let listener = tokio::net::TcpListener::bind(&args.bind).await?;
    info!("RootMote Cloud Relay & Admin Console listening on http://{}/admin", args.bind);
    axum::serve(listener, app).await?;
    Ok(())
}

type ApiErr = (StatusCode, Json<ErrRes>);

fn err(code: StatusCode, msg: impl Into<String>) -> ApiErr {
    (code, Json(ErrRes { error: msg.into() }))
}

fn extract_user(headers: &HeaderMap, st: &AppState) -> Result<db::UserRecord, ApiErr> {
    let auth_hdr = headers
        .get("authorization")
        .and_then(|v| v.to_str().ok())
        .unwrap_or("");
    let token = auth_hdr.strip_prefix("Bearer ").unwrap_or("");
    if token.is_empty() {
        return Err(err(StatusCode::UNAUTHORIZED, "Token manquant"));
    }
    let claims = auth::verify_jwt(token, &st.jwt_secret)
        .map_err(|_| err(StatusCode::UNAUTHORIZED, "Session expirée ou invalide"))?;
    let user = st
        .db
        .find_user_by_id(&claims.sub)
        .unwrap_or(None)
        .ok_or_else(|| err(StatusCode::UNAUTHORIZED, "Compte introuvable"))?;
    if user.banned {
        return Err(err(StatusCode::FORBIDDEN, "Compte banni par l'administrateur"));
    }
    if user.is_suspended() {
        return Err(err(StatusCode::FORBIDDEN, "Compte temporairement suspendu"));
    }
    Ok(user)
}

fn require_admin(headers: &HeaderMap, st: &AppState) -> Result<db::UserRecord, ApiErr> {
    let user = extract_user(headers, st)?;
    if user.role != "admin" {
        return Err(err(StatusCode::FORBIDDEN, "Accès administrateur requis"));
    }
    Ok(user)
}

async fn public_config(State(st): State<AppState>) -> Json<serde_json::Value> {
    let settings = st.db.get_settings().unwrap_or_default();
    Json(serde_json::json!({
        "site_name": settings.get("site_name").cloned().unwrap_or_else(|| "RootMote".into()),
        "logo_url": settings.get("logo_url").cloned().unwrap_or_default(),
        "contact_email": settings.get("contact_email").cloned().unwrap_or_else(|| "contact@rootmote.app".into()),
        "github_url": settings.get("github_url").cloned().unwrap_or_else(|| "https://github.com/nelson-siebi/rootmote".into()),
        "ads_enabled": settings.get("ads_enabled").map(|v| v == "true").unwrap_or(true),
        "ads_frequency_sec": settings.get("ads_frequency_sec").and_then(|s| s.parse::<i64>().ok()).unwrap_or(180),
        "ads_banner_text": settings.get("ads_banner_text").cloned().unwrap_or_default(),
        "admob_app_id": settings.get("admob_app_id").cloned().unwrap_or_default(),
        "admob_banner_id": settings.get("admob_banner_id").cloned().unwrap_or_default(),
        "admob_interstitial_id": settings.get("admob_interstitial_id").cloned().unwrap_or_default(),
        "seo_description": settings.get("seo_description").cloned().unwrap_or_default(),
        "seo_keywords": settings.get("seo_keywords").cloned().unwrap_or_default(),
        "currency": "XOF",
        "payment_provider": "Nelsius Pay",
        "email_provider": "Notideus",
        "publisher": "Nelsius Studio Ltd."
    }))
}

async fn public_ads(State(st): State<AppState>) -> Json<serde_json::Value> {
    let settings = st.db.get_settings().unwrap_or_default();
    let enabled = settings.get("ads_enabled").map(|v| v == "true").unwrap_or(true);
    let freq = settings
        .get("ads_frequency_sec")
        .and_then(|s| s.parse::<i64>().ok())
        .unwrap_or(180);
    let ads = if enabled {
        st.db.list_ads(true).unwrap_or_default()
    } else {
        Vec::new()
    };
    Json(serde_json::json!({
        "ads_enabled": enabled,
        "ads_frequency_sec": freq,
        "ads": ads,
    }))
}

async fn public_track_ad(
    State(st): State<AppState>,
    Path(id): Path<String>,
    Json(req): Json<AdTrackReq>,
) -> StatusCode {
    let _ = st.db.track_ad_event(&id, &req.event);
    StatusCode::OK
}

async fn public_plans(State(st): State<AppState>) -> Json<Vec<PricingPlan>> {
    let plans = st
        .db
        .list_plans()
        .unwrap_or_default()
        .into_iter()
        .filter(|p| p.active)
        .collect();
    Json(plans)
}

async fn fetch_cached_github_release(st: &AppState) -> Option<serde_json::Value> {
    {
        let guard = st.release_cache.read().await;
        if let Some((at, ref val)) = *guard {
            if at.elapsed() < std::time::Duration::from_secs(300) {
                return Some(val.clone());
            }
        }
    }
    let client = reqwest::Client::builder()
        .timeout(std::time::Duration::from_secs(4))
        .build()
        .ok()?;
    let resp = client
        .get("https://api.github.com/repos/nelson-siebi/rootmote/releases/latest")
        .header("User-Agent", "RootMote-Relay")
        .send()
        .await
        .ok()?;
    if !resp.status().is_success() {
        return None;
    }
    let mut val: serde_json::Value = resp.json().await.ok()?;
    if let Some(info_url) = val
        .get("assets")
        .and_then(|a| a.as_array())
        .and_then(|arr| {
            arr.iter()
                .find(|a| a.get("name").and_then(|n| n.as_str()) == Some("release-info.json"))
                .and_then(|a| a.get("browser_download_url").and_then(|u| u.as_str()))
                .map(|s| s.to_string())
        })
    {
        if let Ok(r2) = client
            .get(&info_url)
            .header("User-Agent", "RootMote-Relay")
            .send()
            .await
        {
            if r2.status().is_success() {
                if let Ok(info_val) = r2.json::<serde_json::Value>().await {
                    if let Some(bn) = info_val.get("build_number").and_then(|v| v.as_u64()) {
                        val["_rootmote_build_number"] = serde_json::json!(bn);
                    }
                }
            }
        }
    }
    *st.release_cache.write().await = Some((std::time::Instant::now(), val.clone()));
    Some(val)
}

async fn public_downloads(State(st): State<AppState>) -> Json<serde_json::Value> {
    let settings = st.db.get_settings().unwrap_or_default();
    let github_url = settings
        .get("github_url")
        .cloned()
        .unwrap_or_else(|| "https://github.com/nelson-siebi/rootmote".into());
    let base_dl = format!("{}/releases/latest/download", github_url.trim_end_matches('/'));
    let get_url = |key: &str, file: &str| {
        settings
            .get(key)
            .filter(|v| !v.trim().is_empty())
            .cloned()
            .unwrap_or_else(|| format!("{base_dl}/{file}"))
    };

    let gh = fetch_cached_github_release(&st).await;
    let gh_tag = gh
        .as_ref()
        .and_then(|v| v.get("tag_name").and_then(|s| s.as_str()))
        .map(|s| s.trim_start_matches('v').to_string());
    let build_number = gh
        .as_ref()
        .and_then(|v| v.get("_rootmote_build_number").and_then(|n| n.as_u64()))
        .unwrap_or(0);
    let find_asset_ts = |name: &str| -> Option<String> {
        gh.as_ref()?
            .get("assets")?
            .as_array()?
            .iter()
            .find(|a| a.get("name").and_then(|n| n.as_str()) == Some(name))
            .and_then(|a| a.get("updated_at").and_then(|u| u.as_str()))
            .map(|s| s.to_string())
    };

    Json(serde_json::json!({
        "version": gh_tag.unwrap_or_else(|| settings.get("app_version").cloned().unwrap_or_else(|| "0.2.0".into())),
        "build_number": build_number,
        "apk_updated_at": find_asset_ts("rootmote-android.apk"),
        "setup_updated_at": find_asset_ts("RootMote-Setup.exe"),
        "windows_url": get_url("download_windows_url", "RootMote-Setup.exe"),
        "android_url": get_url("download_android_url", "rootmote-android.apk"),
        "android_32_url": get_url("download_android_32_url", "rootmote-android-32bit.apk"),
        "linux_url": get_url("download_linux_url", "rootmote-server-linux"),
        "relay_url": get_url("download_relay_url", "rootmote-relay-linux"),
        "releases_url": format!("{}/releases", github_url.trim_end_matches('/'))
    }))
}

fn gen_otp_code() -> String {
    use rand::Rng;
    let n: u32 = rand::thread_rng().gen_range(100_000..=999_999);
    n.to_string()
}

#[derive(Deserialize)]
struct VerifyEmailReq {
    email: String,
    code: String,
}

#[derive(Deserialize)]
struct EmailOnlyReq {
    email: String,
}

#[derive(Deserialize)]
struct ResetPassReq {
    email: String,
    code: String,
    new_password: String,
}

async fn register(
    State(st): State<AppState>,
    Json(req): Json<RegisterReq>,
) -> Result<Json<serde_json::Value>, ApiErr> {
    if !req.email.contains('@') || req.password.len() < 6 {
        return Err(err(
            StatusCode::BAD_REQUEST,
            "Email invalide ou mot de passe < 6 caractères",
        ));
    }
    if st.db.find_user_by_email(&req.email).unwrap_or(None).is_some() {
        return Err(err(StatusCode::CONFLICT, "Un compte existe déjà avec cet email"));
    }
    let force_admin = st
        .admin_email
        .as_deref()
        .map(|a| a.eq_ignore_ascii_case(req.email.trim()))
        .unwrap_or(false);
    let hash = auth::hash_password(&req.password)
        .map_err(|e| err(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
    let user = st
        .db
        .create_user(&req.email, &req.display_name, &hash, force_admin)
        .map_err(|e| err(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;

    let has_mail = st
        .db
        .get_settings()
        .ok()
        .and_then(|s| s.get("notideus_api_key").cloned())
        .map(|k| !k.trim().is_empty())
        .unwrap_or(false);

    if user.role != "admin" && has_mail {
        let code = gen_otp_code();
        let _ = st.db.set_auth_code(&user.email, "verify", &code, 900);
        let db = st.db.clone();
        let em = user.email.clone();
        tokio::spawn(async move {
            send_notideus_email(
                &db,
                &em,
                "Code de vérification RootMote",
                &format!("Bienvenue sur RootMote !\nVotre code de vérification est : {code}\nValide pendant 15 minutes."),
            )
            .await;
        });
        return Ok(Json(serde_json::json!({
            "needs_verification": true,
            "email": user.email,
        })));
    }

    let _ = st.db.mark_email_verified(&user.email);
    let token = auth::create_jwt(&user.id, &user.email, &st.jwt_secret)
        .map_err(|e| err(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
    Ok(Json(serde_json::json!({
        "needs_verification": false,
        "token": token,
        "user": user,
    })))
}

async fn login(
    State(st): State<AppState>,
    Json(req): Json<LoginReq>,
) -> Result<Json<AuthRes>, ApiErr> {
    let user = st
        .db
        .find_user_by_email(&req.email)
        .unwrap_or(None)
        .ok_or_else(|| err(StatusCode::UNAUTHORIZED, "Identifiants incorrects"))?;
    if user.banned {
        return Err(err(StatusCode::FORBIDDEN, "Ce compte a été banni"));
    }
    if user.is_suspended() {
        return Err(err(StatusCode::FORBIDDEN, "Ce compte est temporairement suspendu"));
    }
    if !auth::verify_password(&req.password, &user.password_hash) {
        return Err(err(StatusCode::UNAUTHORIZED, "Identifiants incorrects"));
    }
    if !st.db.is_email_verified(&user.email) {
        return Err(err(
            StatusCode::FORBIDDEN,
            "EMAIL_NOT_VERIFIED: Vérifiez votre email avec le code reçu.",
        ));
    }
    let token = auth::create_jwt(&user.id, &user.email, &st.jwt_secret)
        .map_err(|e| err(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
    Ok(Json(AuthRes { token, user }))
}

async fn verify_email(
    State(st): State<AppState>,
    Json(req): Json<VerifyEmailReq>,
) -> Result<Json<AuthRes>, ApiErr> {
    let ok = st
        .db
        .verify_auth_code(&req.email, "verify", &req.code)
        .unwrap_or(false);
    if !ok {
        return Err(err(StatusCode::BAD_REQUEST, "Code invalide ou expiré"));
    }
    let _ = st.db.mark_email_verified(&req.email);
    let user = st
        .db
        .find_user_by_email(&req.email)
        .unwrap_or(None)
        .ok_or_else(|| err(StatusCode::NOT_FOUND, "Compte introuvable"))?;
    let token = auth::create_jwt(&user.id, &user.email, &st.jwt_secret)
        .map_err(|e| err(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
    Ok(Json(AuthRes { token, user }))
}

async fn resend_code(
    State(st): State<AppState>,
    Json(req): Json<EmailOnlyReq>,
) -> Result<Json<serde_json::Value>, ApiErr> {
    if let Ok(Some(user)) = st.db.find_user_by_email(&req.email) {
        let code = gen_otp_code();
        let _ = st.db.set_auth_code(&user.email, "verify", &code, 900);
        let db = st.db.clone();
        let em = user.email.clone();
        tokio::spawn(async move {
            send_notideus_email(
                &db,
                &em,
                "Nouveau code de vérification RootMote",
                &format!("Votre code de vérification est : {code}\nValide pendant 15 minutes."),
            )
            .await;
        });
    }
    Ok(Json(serde_json::json!({ "sent": true })))
}

async fn forgot_password(
    State(st): State<AppState>,
    Json(req): Json<EmailOnlyReq>,
) -> Result<Json<serde_json::Value>, ApiErr> {
    if let Ok(Some(user)) = st.db.find_user_by_email(&req.email) {
        let code = gen_otp_code();
        let _ = st.db.set_auth_code(&user.email, "reset", &code, 900);
        let db = st.db.clone();
        let em = user.email.clone();
        tokio::spawn(async move {
            send_notideus_email(
                &db,
                &em,
                "Réinitialisation mot de passe RootMote",
                &format!("Votre code de réinitialisation est : {code}\nValide pendant 15 minutes."),
            )
            .await;
        });
    }
    Ok(Json(serde_json::json!({ "sent": true })))
}

async fn reset_password(
    State(st): State<AppState>,
    Json(req): Json<ResetPassReq>,
) -> Result<Json<serde_json::Value>, ApiErr> {
    if req.new_password.len() < 6 {
        return Err(err(StatusCode::BAD_REQUEST, "Mot de passe < 6 caractères"));
    }
    let ok = st
        .db
        .verify_auth_code(&req.email, "reset", &req.code)
        .unwrap_or(false);
    if !ok {
        return Err(err(StatusCode::BAD_REQUEST, "Code invalide ou expiré"));
    }
    let hash = auth::hash_password(&req.new_password)
        .map_err(|e| err(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
    st.db
        .update_password(&req.email, &hash)
        .map_err(|e| err(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
    Ok(Json(serde_json::json!({ "reset": true })))
}

async fn me(State(st): State<AppState>, headers: HeaderMap) -> Result<Json<db::UserRecord>, ApiErr> {
    Ok(Json(extract_user(&headers, &st)?))
}

#[derive(Deserialize)]
struct UpdateProfileReq {
    display_name: Option<String>,
    current_password: Option<String>,
    new_password: Option<String>,
}

async fn update_profile(
    State(st): State<AppState>,
    headers: HeaderMap,
    Json(req): Json<UpdateProfileReq>,
) -> Result<Json<db::UserRecord>, ApiErr> {
    let user = extract_user(&headers, &st)?;
    if let Some(name) = req.display_name {
        let trimmed = name.trim();
        if trimmed.is_empty() || trimmed.len() > 60 {
            return Err(err(StatusCode::BAD_REQUEST, "Nom d'affichage invalide (1-60 caractères)"));
        }
        st.db
            .update_user_profile(&user.id, trimmed)
            .map_err(|e| err(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
    }
    if let Some(new_pw) = req.new_password {
        if !new_pw.is_empty() {
            if new_pw.len() < 6 {
                return Err(err(StatusCode::BAD_REQUEST, "Nouveau mot de passe < 6 caractères"));
            }
            let cur = req.current_password.unwrap_or_default();
            if !auth::verify_password(&cur, &user.password_hash) {
                return Err(err(StatusCode::UNAUTHORIZED, "Mot de passe actuel incorrect"));
            }
            let hash = auth::hash_password(&new_pw)
                .map_err(|e| err(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
            st.db
                .update_password(&user.email, &hash)
                .map_err(|e| err(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
        }
    }
    let updated = st
        .db
        .find_user_by_id(&user.id)
        .unwrap_or(None)
        .ok_or_else(|| err(StatusCode::NOT_FOUND, "Compte introuvable"))?;
    Ok(Json(updated))
}

async fn my_payments(
    State(st): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<Vec<db::PaymentRecord>>, ApiErr> {
    let user = extract_user(&headers, &st)?;
    Ok(Json(st.db.list_user_payments(&user.id).unwrap_or_default()))
}

async fn list_devices(
    State(st): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<Vec<db::DeviceRecord>>, ApiErr> {
    let user = extract_user(&headers, &st)?;
    let mut devices = st.db.list_devices(&user.id).unwrap_or_default();
    for dev in &mut devices {
        dev.online = st.tunnels.is_online(&dev.id).await;
    }
    Ok(Json(devices))
}

async fn delete_device(
    State(st): State<AppState>,
    headers: HeaderMap,
    Path(id): Path<String>,
) -> Result<StatusCode, ApiErr> {
    let user = extract_user(&headers, &st)?;
    let _ = st.db.delete_device(&user.id, &id);
    Ok(StatusCode::NO_CONTENT)
}

async fn billing_checkout(
    State(st): State<AppState>,
    headers: HeaderMap,
    Json(req): Json<CheckoutReq>,
) -> Result<Json<CheckoutRes>, ApiErr> {
    let user = extract_user(&headers, &st)?;
    let plan = st
        .db
        .list_plans()
        .unwrap_or_default()
        .into_iter()
        .find(|p| p.id == req.plan_id && p.active)
        .ok_or_else(|| err(StatusCode::NOT_FOUND, "Offre introuvable"))?;

    let mut final_amount = plan.price_xof;
    let mut discount = 0i64;
    let mut valid_code = None;

    if let Some(ref raw_code) = req.promo_code {
        if !raw_code.trim().is_empty() {
            let promo = st
                .db
                .find_valid_promo(raw_code)
                .unwrap_or(None)
                .ok_or_else(|| err(StatusCode::BAD_REQUEST, "Code promo invalide ou expiré"))?;
            discount = if promo.discount_type == "percent" {
                (plan.price_xof * promo.value) / 100
            } else {
                promo.value
            };
            final_amount = (plan.price_xof - discount).max(0);
            valid_code = Some(promo.code);
        }
    }

    let (_, tx_ref) = st
        .db
        .create_payment(&user.id, &plan.id, final_amount, valid_code.as_deref())
        .map_err(|e| err(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;

    let settings = st.db.get_settings().unwrap_or_default();
    let raw_base = settings
        .get("nelsius_api_url")
        .cloned()
        .unwrap_or_else(|| "https://api.nelsiuspay.com/api/v1".into());
    let trimmed = raw_base.trim().trim_end_matches('/');
    let api_base = if trimmed.ends_with("/api/v1") {
        trimmed.to_string()
    } else if trimmed.ends_with("/v1") {
        format!("{}/api/v1", trimmed.trim_end_matches("/v1"))
    } else {
        format!("{trimmed}/api/v1")
    };

    let api_key = settings
        .get("nelsius_api_key")
        .filter(|s| !s.trim().is_empty())
        .or_else(|| settings.get("nelsius_pay_secret").filter(|s| !s.trim().is_empty()))
        .cloned()
        .unwrap_or_default();

    let secret_key = settings
        .get("nelsius_pay_secret")
        .filter(|s| !s.trim().is_empty())
        .cloned()
        .unwrap_or_else(|| api_key.clone());

    if api_key.trim().is_empty() {
        return Err(err(
            StatusCode::BAD_REQUEST,
            "Clé API Nelsius Pay non configurée dans /admin#apikeys",
        ));
    }

    let currency = "XAF".to_string();
    let return_url = format!("https://rootmote.izyboost.site/account?ref={tx_ref}");
    let cancel_url = "https://rootmote.izyboost.site/account?cancelled=1".to_string();

    let http = reqwest::Client::builder()
        .timeout(std::time::Duration::from_secs(12))
        .build()
        .map_err(|e| err(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;

    let nelsius_res = http
        .post(format!("{api_base}/checkout/initiate"))
        .header("X-Api-Key", api_key.trim())
        .header("X-Api-Secret", secret_key.trim())
        .json(&serde_json::json!({
            "amount": final_amount,
            "currency": currency,
            "customer_email": user.email,
            "reference": tx_ref,
            "return_url": return_url,
            "cancel_url": cancel_url,
            "metadata": { "plan": plan.name, "email": user.email },
        }))
        .send()
        .await
        .map_err(|e| err(StatusCode::BAD_GATEWAY, format!("Erreur connexion Nelsius Pay: {e}")))?;

    let status_code = nelsius_res.status();
    let body_json: serde_json::Value = nelsius_res
        .json()
        .await
        .unwrap_or_else(|_| serde_json::json!({}));

    if !status_code.is_success() {
        let api_msg = body_json
            .get("message")
            .or_else(|| body_json.get("error"))
            .and_then(|v| v.as_str())
            .unwrap_or("Refusé par Nelsius Pay");
        return Err(err(
            StatusCode::BAD_GATEWAY,
            format!("Nelsius Pay ({status_code}): {api_msg}"),
        ));
    }

    let checkout_url = body_json
        .get("payment_url")
        .or_else(|| body_json.get("checkout_url"))
        .or_else(|| body_json.get("url"))
        .or_else(|| body_json.pointer("/data/payment_url"))
        .or_else(|| body_json.pointer("/data/checkout_url"))
        .or_else(|| body_json.pointer("/data/url"))
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_string();

    if checkout_url.is_empty() {
        return Err(err(
            StatusCode::BAD_GATEWAY,
            format!("URL de paiement absente de la réponse Nelsius Pay: {body_json}"),
        ));
    }

    Ok(Json(CheckoutRes {
        tx_ref,
        amount_xof: final_amount,
        currency,
        provider: "Nelsius Pay".into(),
        checkout_url,
        discount_applied: discount,
    }))
}

async fn billing_verify(
    State(st): State<AppState>,
    headers: HeaderMap,
    Path(tx_ref): Path<String>,
) -> Result<Json<serde_json::Value>, ApiErr> {
    let _ = extract_user(&headers, &st)?;
    let settings = st.db.get_settings().unwrap_or_default();
    let raw_base = settings
        .get("nelsius_api_url")
        .cloned()
        .unwrap_or_else(|| "https://api.nelsiuspay.com/api/v1".into());
    let trimmed = raw_base.trim().trim_end_matches('/');
    let api_base = if trimmed.ends_with("/api/v1") {
        trimmed.to_string()
    } else if trimmed.ends_with("/v1") {
        format!("{}/api/v1", trimmed.trim_end_matches("/v1"))
    } else {
        format!("{trimmed}/api/v1")
    };
    let api_key = settings
        .get("nelsius_api_key")
        .filter(|s| !s.trim().is_empty())
        .or_else(|| settings.get("nelsius_pay_secret").filter(|s| !s.trim().is_empty()))
        .cloned()
        .unwrap_or_default();

    let secret_key = settings
        .get("nelsius_pay_secret")
        .filter(|s| !s.trim().is_empty())
        .cloned()
        .unwrap_or_else(|| api_key.clone());

    let http = reqwest::Client::builder()
        .timeout(std::time::Duration::from_secs(10))
        .build()
        .map_err(|e| err(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;

    let resp = http
        .get(format!("{api_base}/payments/{tx_ref}"))
        .header("X-Api-Key", api_key.trim())
        .header("X-Api-Secret", secret_key.trim())
        .send()
        .await
        .map_err(|e| err(StatusCode::BAD_GATEWAY, format!("Erreur vérification: {e}")))?;

    let v: serde_json::Value = resp.json().await.unwrap_or_else(|_| serde_json::json!({}));
    let pay_status = v
        .get("status")
        .or_else(|| v.pointer("/data/status"))
        .and_then(|x| x.as_str())
        .unwrap_or("")
        .to_lowercase();

    let mut activated = false;
    if matches!(pay_status.as_str(), "paid" | "success" | "completed" | "succeeded") {
        if let Ok(Some((user_id, _))) = st.db.confirm_payment(&tx_ref) {
            activated = true;
            if let Ok(Some(u)) = st.db.find_user_by_id(&user_id) {
                let _ = st.db.log_email(&u.email, "Abonnement RootMote Pro activé (Nelsius Pay)", "queued");
            }
        }
    }
    Ok(Json(serde_json::json!({
        "tx_ref": tx_ref,
        "status": pay_status,
        "activated": activated,
    })))
}

async fn nelsius_webhook(
    State(st): State<AppState>,
    headers: HeaderMap,
    body: Bytes,
) -> Result<StatusCode, ApiErr> {
    let settings = st.db.get_settings().unwrap_or_default();
    let expected_secret = settings.get("nelsius_webhook_secret").cloned().unwrap_or_default();
    if !expected_secret.trim().is_empty() {
        use hmac::{Hmac, Mac};
        use sha2::Sha256;
        let provided = headers
            .get("x-nelsius-signature")
            .and_then(|v| v.to_str().ok())
            .unwrap_or("")
            .trim();
        let mut hmac_ok = provided == expected_secret.trim();
        if !hmac_ok {
            if let Ok(mut mac) = Hmac::<Sha256>::new_from_slice(expected_secret.trim().as_bytes()) {
                mac.update(&body);
                let hex_sig: String = mac
                    .finalize()
                    .into_bytes()
                    .iter()
                    .map(|b| format!("{b:02x}"))
                    .collect();
                hmac_ok = provided.eq_ignore_ascii_case(&hex_sig)
                    || provided.eq_ignore_ascii_case(&format!("sha256={hex_sig}"));
            }
        }
        if !hmac_ok {
            return Err(err(StatusCode::UNAUTHORIZED, "Signature webhook invalide"));
        }
    }

    let v: serde_json::Value = serde_json::from_slice(&body)
        .map_err(|_| err(StatusCode::BAD_REQUEST, "JSON webhook invalide"))?;

    let tx_ref = v
        .get("tx_ref")
        .or_else(|| v.get("reference"))
        .or_else(|| v.pointer("/data/reference"))
        .or_else(|| v.pointer("/data/tx_ref"))
        .and_then(|x| x.as_str())
        .unwrap_or("");

    let status_str = v
        .get("status")
        .or_else(|| v.pointer("/data/status"))
        .or_else(|| v.get("event"))
        .and_then(|x| x.as_str())
        .unwrap_or("")
        .to_lowercase();

    if !tx_ref.is_empty()
        && matches!(
            status_str.as_str(),
            "paid" | "success" | "completed" | "succeeded" | "payment.succeeded" | "checkout.completed"
        )
    {
        if let Ok(Some((user_id, _))) = st.db.confirm_payment(tx_ref) {
            if let Ok(Some(u)) = st.db.find_user_by_id(&user_id) {
                let _ = st
                    .db
                    .log_email(&u.email, "Abonnement RootMote Pro activé (Nelsius Pay)", "queued");
            }
        }
    }
    Ok(StatusCode::OK)
}

async fn admin_overview(
    State(st): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<serde_json::Value>, ApiErr> {
    let _ = require_admin(&headers, &st)?;
    let users = st.db.list_all_users().unwrap_or_default();
    let payments = st.db.list_payments().unwrap_or_default();
    let pro_users = users.iter().filter(|u| u.is_pro_active()).count();
    let revenue_xof: i64 = payments
        .iter()
        .filter(|p| p.status == "paid")
        .map(|p| p.amount_xof)
        .sum();
    let online_pcs = st.tunnels.online_count().await;
    let bytes_relayed = st.tunnels.bytes_relayed();
    let total_sessions = st.tunnels.total_sessions();

    Ok(Json(serde_json::json!({
        "total_users": users.len(),
        "pro_users": pro_users,
        "free_users": users.len().saturating_sub(pro_users),
        "revenue_xof": revenue_xof,
        "online_pcs": online_pcs,
        "bytes_relayed": bytes_relayed,
        "total_sessions": total_sessions,
    })))
}

async fn admin_users(
    State(st): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<Vec<db::UserRecord>>, ApiErr> {
    let _ = require_admin(&headers, &st)?;
    Ok(Json(st.db.list_all_users().unwrap_or_default()))
}

async fn admin_update_user(
    State(st): State<AppState>,
    headers: HeaderMap,
    Path(id): Path<String>,
    Json(req): Json<AdminUpdateUserReq>,
) -> Result<StatusCode, ApiErr> {
    let _ = require_admin(&headers, &st)?;
    let exp = req.plan_days.map(|d| db::unix_now() + d * 86_400);
    let sus = req.suspended_days.map(|d| {
        if d <= 0 {
            0
        } else {
            db::unix_now() + d * 86_400
        }
    });
    st.db
        .update_user_admin(
            &id,
            req.plan.as_deref(),
            exp,
            req.role.as_deref(),
            req.banned,
            sus,
        )
        .map_err(|e| err(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
    Ok(StatusCode::OK)
}

async fn admin_delete_user(
    State(st): State<AppState>,
    headers: HeaderMap,
    Path(id): Path<String>,
) -> Result<StatusCode, ApiErr> {
    let _ = require_admin(&headers, &st)?;
    st.db
        .delete_user(&id)
        .map_err(|e| err(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
    Ok(StatusCode::OK)
}

async fn admin_list_ads(
    State(st): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<Vec<AdCampaign>>, ApiErr> {
    let _ = require_admin(&headers, &st)?;
    Ok(Json(st.db.list_ads(false).unwrap_or_default()))
}

async fn admin_upsert_ad(
    State(st): State<AppState>,
    headers: HeaderMap,
    Json(ad): Json<AdCampaign>,
) -> Result<StatusCode, ApiErr> {
    let _ = require_admin(&headers, &st)?;
    st.db
        .upsert_ad(&ad)
        .map_err(|e| err(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
    Ok(StatusCode::OK)
}

async fn admin_delete_ad(
    State(st): State<AppState>,
    headers: HeaderMap,
    Path(id): Path<String>,
) -> Result<StatusCode, ApiErr> {
    let _ = require_admin(&headers, &st)?;
    st.db
        .delete_ad(&id)
        .map_err(|e| err(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
    Ok(StatusCode::OK)
}

async fn admin_upsert_plan(
    State(st): State<AppState>,
    headers: HeaderMap,
    Json(plan): Json<PricingPlan>,
) -> Result<StatusCode, ApiErr> {
    let _ = require_admin(&headers, &st)?;
    st.db
        .upsert_plan(&plan)
        .map_err(|e| err(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
    Ok(StatusCode::OK)
}

async fn admin_list_promos(
    State(st): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<Vec<PromoCode>>, ApiErr> {
    let _ = require_admin(&headers, &st)?;
    Ok(Json(st.db.list_promos().unwrap_or_default()))
}

async fn admin_upsert_promo(
    State(st): State<AppState>,
    headers: HeaderMap,
    Json(promo): Json<PromoCode>,
) -> Result<StatusCode, ApiErr> {
    let _ = require_admin(&headers, &st)?;
    st.db
        .upsert_promo(&promo)
        .map_err(|e| err(StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
    Ok(StatusCode::OK)
}

async fn admin_list_payments(
    State(st): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<Vec<db::PaymentRecord>>, ApiErr> {
    let _ = require_admin(&headers, &st)?;
    Ok(Json(st.db.list_payments().unwrap_or_default()))
}

async fn admin_manual_confirm_payment(
    State(st): State<AppState>,
    headers: HeaderMap,
    Path(tx_ref): Path<String>,
) -> Result<StatusCode, ApiErr> {
    let _ = require_admin(&headers, &st)?;
    let _ = st.db.confirm_payment(&tx_ref);
    Ok(StatusCode::OK)
}

async fn admin_get_settings(
    State(st): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<HashMap<String, String>>, ApiErr> {
    let _ = require_admin(&headers, &st)?;
    Ok(Json(st.db.get_settings().unwrap_or_default()))
}

async fn admin_update_settings(
    State(st): State<AppState>,
    headers: HeaderMap,
    Json(map): Json<HashMap<String, String>>,
) -> Result<StatusCode, ApiErr> {
    let _ = require_admin(&headers, &st)?;
    for (k, v) in map {
        let _ = st.db.set_setting(&k, &v);
    }
    Ok(StatusCode::OK)
}

async fn admin_email_logs(
    State(st): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<Vec<db::EmailLog>>, ApiErr> {
    let _ = require_admin(&headers, &st)?;
    Ok(Json(st.db.list_email_logs().unwrap_or_default()))
}

async fn admin_broadcast_email(
    State(st): State<AppState>,
    headers: HeaderMap,
    Json(req): Json<BroadcastEmailReq>,
) -> Result<Json<serde_json::Value>, ApiErr> {
    let _ = require_admin(&headers, &st)?;
    let users = st.db.list_all_users().unwrap_or_default();
    let targets: Vec<_> = users
        .into_iter()
        .filter(|u| match req.audience.as_str() {
            "pro" => u.is_pro_active(),
            "free" => !u.is_pro_active(),
            _ => true,
        })
        .collect();

    let count = targets.len();
    for u in targets {
        let db = st.db.clone();
        let email = u.email.clone();
        let subj = req.subject.clone();
        let body = req.body.clone();
        tokio::spawn(async move {
            send_notideus_email(&db, &email, &subj, &body).await;
        });
    }
    Ok(Json(serde_json::json!({ "queued": count })))
}

async fn send_notideus_email(db: &Database, to: &str, subject: &str, body_text: &str) {
    let settings = db.get_settings().unwrap_or_default();
    let api_key = settings.get("notideus_api_key").cloned().unwrap_or_default();
    if api_key.trim().is_empty() {
        let _ = db.log_email(to, subject, "queued_no_key");
        return;
    }
    let base = settings
        .get("notideus_api_url")
        .cloned()
        .unwrap_or_else(|| "https://api.notideus.com/v1".into());
    let from_email = settings
        .get("notideus_from_email")
        .cloned()
        .unwrap_or_else(|| "no-reply@rootmote.app".into());
    let from_name = settings
        .get("notideus_sender_name")
        .cloned()
        .unwrap_or_else(|| "RootMote".into());

    let url = format!("{}/emails/send", base.trim().trim_end_matches('/'));
    let client = reqwest::Client::builder()
        .timeout(std::time::Duration::from_secs(10))
        .build();
    let Ok(http) = client else {
        let _ = db.log_email(to, subject, "client_err");
        return;
    };
    let res = http
        .post(&url)
        .bearer_auth(api_key.trim())
        .json(&serde_json::json!({
            "from": format!("{from_name} <{from_email}>"),
            "to": to,
            "subject": subject,
            "text": body_text,
            "html": format!("<p>{}</p>", body_text.replace('\n', "<br/>")),
        }))
        .send()
        .await;

    match res {
        Ok(r) if r.status().is_success() => {
            let _ = db.log_email(to, subject, "sent");
        }
        Ok(r) => {
            let _ = db.log_email(to, subject, &format!("http_{}", r.status().as_u16()));
        }
        Err(_) => {
            let _ = db.log_email(to, subject, "network_err");
        }
    }
}

async fn ws_pc(
    State(st): State<AppState>,
    Query(q): Query<PcWsQuery>,
    ws: WebSocketUpgrade,
) -> impl IntoResponse {
    let Ok(claims) = auth::verify_jwt(&q.token, &st.jwt_secret) else {
        return StatusCode::UNAUTHORIZED.into_response();
    };
    let user_opt = st.db.find_user_by_id(&claims.sub).unwrap_or(None);
    let is_pro = user_opt
        .as_ref()
        .map(|u| u.is_pro_active())
        .unwrap_or(false);
    let owner_email = q
        .email
        .clone()
        .or_else(|| user_opt.map(|u| u.email));
    let os = q.os.unwrap_or_else(|| "unknown".into());
    let _ = st.db.upsert_device(&q.device_id, &claims.sub, &q.name, &os);

    let require_pin = q.require_pin.unwrap_or(true);
    let access_pin = if require_pin {
        let raw = q.access_pin.unwrap_or_else(|| "0000".to_string());
        let clean: String = raw.chars().filter(|c| c.is_ascii_digit()).take(4).collect();
        Some(if clean.len() == 4 { clean } else { "0000".to_string() })
    } else {
        None
    };
    let allow_guest = q.allow_guest.unwrap_or(true);

    let tunnels = st.tunnels.clone();
    ws.on_upgrade(move |socket| async move {
        tunnels
            .register_pc(
                q.device_id,
                claims.sub,
                q.name,
                owner_email,
                access_pin,
                allow_guest,
                is_pro,
                socket,
            )
            .await;
    })
}

async fn update_device_access(
    State(st): State<AppState>,
    Path(device_id): Path<String>,
    headers: HeaderMap,
    Json(req): Json<UpdateAccessReq>,
) -> impl IntoResponse {
    let Some(token) = headers
        .get("authorization")
        .and_then(|v| v.to_str().ok())
        .and_then(|s| s.strip_prefix("Bearer "))
    else {
        return (StatusCode::UNAUTHORIZED, Json(serde_json::json!({"error": "Non authentifié"}))).into_response();
    };
    let Ok(claims) = auth::verify_jwt(token, &st.jwt_secret) else {
        return (StatusCode::UNAUTHORIZED, Json(serde_json::json!({"error": "Token invalide"}))).into_response();
    };
    let require_pin = req.require_pin.unwrap_or(true);
    let access_pin = if require_pin {
        let raw = req.access_pin.unwrap_or_else(|| "0000".to_string());
        let clean: String = raw.chars().filter(|c| c.is_ascii_digit()).take(4).collect();
        Some(if clean.len() == 4 { clean } else { "0000".to_string() })
    } else {
        None
    };
    let allow_guest = req.allow_guest.unwrap_or(true);
    let updated = st
        .tunnels
        .update_host_access(&device_id, &claims.sub, access_pin, allow_guest)
        .await;
    Json(serde_json::json!({ "ok": true, "live_updated": updated })).into_response()
}

async fn guest_check(
    State(st): State<AppState>,
    Query(q): Query<GuestQuery>,
) -> impl IntoResponse {
    let target = q.target.unwrap_or_default();
    let pin = q.pin.unwrap_or_default();
    match st.tunnels.find_guest_host(&target, &pin).await {
        Ok((dev_id, host)) => Json(serde_json::json!({
            "ok": true,
            "device_id": dev_id,
            "pc_name": host.pc_name,
            "share_code": host.share_code,
        }))
        .into_response(),
        Err(msg) => (
            StatusCode::BAD_REQUEST,
            Json(serde_json::json!({ "ok": false, "error": msg })),
        )
            .into_response(),
    }
}

async fn ws_guest(
    State(st): State<AppState>,
    Query(q): Query<GuestQuery>,
    ws: WebSocketUpgrade,
) -> impl IntoResponse {
    let target = q.target.unwrap_or_default();
    let pin = q.pin.unwrap_or_default();
    let Ok((dev_id, host)) = st.tunnels.find_guest_host(&target, &pin).await else {
        return StatusCode::FORBIDDEN.into_response();
    };
    let tunnels = st.tunnels.clone();
    ws.on_upgrade(move |socket| async move {
        tunnels.attach_guest_client(dev_id, host, socket).await;
    })
}

async fn ws_client(
    State(st): State<AppState>,
    Path(device_id): Path<String>,
    Query(q): Query<ClientWsQuery>,
    ws: WebSocketUpgrade,
) -> impl IntoResponse {
    let Ok(claims) = auth::verify_jwt(&q.token, &st.jwt_secret) else {
        return StatusCode::UNAUTHORIZED.into_response();
    };
    let tunnels = st.tunnels.clone();
    ws.on_upgrade(move |socket| async move {
        tunnels.attach_client(device_id, claims.sub, socket).await;
    })
}
