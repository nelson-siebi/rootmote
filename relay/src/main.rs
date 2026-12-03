mod auth;
mod db;
mod tunnel;

use axum::{
    extract::{Path, Query, State, WebSocketUpgrade},
    http::{HeaderMap, StatusCode},
    response::IntoResponse,
    routing::{delete, get, post},
    Json, Router,
};
use clap::Parser;
use db::Database;
use serde::{Deserialize, Serialize};
use tower_http::cors::{Any, CorsLayer};
use tracing::info;
use tunnel::TunnelRegistry;

#[derive(Parser, Debug)]
#[command(name = "rootmote-relay", version, about = "RootMote Cloud Auth & Tunnel Server")]
struct Args {
    #[arg(long, env = "ROOTMOTE_BIND", default_value = "0.0.0.0:8090")]
    bind: String,

    #[arg(long, env = "ROOTMOTE_DB", default_value = "rootmote.db")]
    db_path: String,

    #[arg(long, env = "ROOTMOTE_JWT_SECRET", default_value = "change-me-in-production-rootmote")]
    jwt_secret: String,
}

#[derive(Clone)]
struct AppState {
    db: Database,
    tunnels: TunnelRegistry,
    jwt_secret: String,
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
}

#[derive(Deserialize)]
struct ClientWsQuery {
    token: String,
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
    };

    let app = Router::new()
        .route("/health", get(|| async { Json(serde_json::json!({ "status": "ok", "service": "rootmote-relay" })) }))
        .route("/api/auth/register", post(register))
        .route("/api/auth/login", post(login))
        .route("/api/auth/me", get(me))
        .route("/api/devices", get(list_devices))
        .route("/api/devices/:id", delete(delete_device))
        .route("/ws/pc", get(ws_pc))
        .route("/ws/client/:device_id", get(ws_client))
        .layer(CorsLayer::new().allow_origin(Any).allow_methods(Any).allow_headers(Any))
        .with_state(state);

    let listener = tokio::net::TcpListener::bind(&args.bind).await?;
    info!("RootMote Cloud Relay listening on http://{}", args.bind);
    axum::serve(listener, app).await?;
    Ok(())
}

fn extract_bearer(headers: &HeaderMap, secret: &str) -> Result<auth::Claims, (StatusCode, Json<ErrRes>)> {
    let auth_hdr = headers
        .get("authorization")
        .and_then(|v| v.to_str().ok())
        .unwrap_or("");
    let token = auth_hdr.strip_prefix("Bearer ").unwrap_or("");
    if token.is_empty() {
        return Err((
            StatusCode::UNAUTHORIZED,
            Json(ErrRes {
                error: "Token manquant".into(),
            }),
        ));
    }
    auth::verify_jwt(token, secret).map_err(|_| {
        (
            StatusCode::UNAUTHORIZED,
            Json(ErrRes {
                error: "Session expirée ou invalide".into(),
            }),
        )
    })
}

async fn register(
    State(st): State<AppState>,
    Json(req): Json<RegisterReq>,
) -> Result<Json<AuthRes>, (StatusCode, Json<ErrRes>)> {
    if !req.email.contains('@') || req.password.len() < 6 {
        return Err((
            StatusCode::BAD_REQUEST,
            Json(ErrRes {
                error: "Email invalide ou mot de passe < 6 caractères".into(),
            }),
        ));
    }
    if st.db.find_user_by_email(&req.email).unwrap_or(None).is_some() {
        return Err((
            StatusCode::CONFLICT,
            Json(ErrRes {
                error: "Un compte existe déjà avec cet email".into(),
            }),
        ));
    }

    let hash = auth::hash_password(&req.password).map_err(|e| {
        (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(ErrRes { error: e.to_string() }),
        )
    })?;
    let user = st
        .db
        .create_user(&req.email, &req.display_name, &hash)
        .map_err(|e| {
            (
                StatusCode::INTERNAL_SERVER_ERROR,
                Json(ErrRes { error: e.to_string() }),
            )
        })?;
    let token = auth::create_jwt(&user.id, &user.email, &st.jwt_secret).map_err(|e| {
        (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(ErrRes { error: e.to_string() }),
        )
    })?;

    Ok(Json(AuthRes { token, user }))
}

async fn login(
    State(st): State<AppState>,
    Json(req): Json<LoginReq>,
) -> Result<Json<AuthRes>, (StatusCode, Json<ErrRes>)> {
    let user = st
        .db
        .find_user_by_email(&req.email)
        .unwrap_or(None)
        .ok_or_else(|| {
            (
                StatusCode::UNAUTHORIZED,
                Json(ErrRes {
                    error: "Identifiants incorrects".into(),
                }),
            )
        })?;

    if !auth::verify_password(&req.password, &user.password_hash) {
        return Err((
            StatusCode::UNAUTHORIZED,
            Json(ErrRes {
                error: "Identifiants incorrects".into(),
            }),
        ));
    }

    let token = auth::create_jwt(&user.id, &user.email, &st.jwt_secret).map_err(|e| {
        (
            StatusCode::INTERNAL_SERVER_ERROR,
            Json(ErrRes { error: e.to_string() }),
        )
    })?;
    Ok(Json(AuthRes { token, user }))
}

async fn me(
    State(st): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<db::UserRecord>, (StatusCode, Json<ErrRes>)> {
    let claims = extract_bearer(&headers, &st.jwt_secret)?;
    let user = st
        .db
        .find_user_by_id(&claims.sub)
        .unwrap_or(None)
        .ok_or_else(|| {
            (
                StatusCode::NOT_FOUND,
                Json(ErrRes {
                    error: "Utilisateur introuvable".into(),
                }),
            )
        })?;
    Ok(Json(user))
}

async fn list_devices(
    State(st): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<Vec<db::DeviceRecord>>, (StatusCode, Json<ErrRes>)> {
    let claims = extract_bearer(&headers, &st.jwt_secret)?;
    let mut devices = st.db.list_devices(&claims.sub).unwrap_or_default();
    for dev in &mut devices {
        dev.online = st.tunnels.is_online(&dev.id).await;
    }
    Ok(Json(devices))
}

async fn delete_device(
    State(st): State<AppState>,
    headers: HeaderMap,
    Path(id): Path<String>,
) -> Result<StatusCode, (StatusCode, Json<ErrRes>)> {
    let claims = extract_bearer(&headers, &st.jwt_secret)?;
    let _ = st.db.delete_device(&claims.sub, &id);
    Ok(StatusCode::NO_CONTENT)
}

async fn ws_pc(
    State(st): State<AppState>,
    Query(q): Query<PcWsQuery>,
    ws: WebSocketUpgrade,
) -> impl IntoResponse {
    let Ok(claims) = auth::verify_jwt(&q.token, &st.jwt_secret) else {
        return StatusCode::UNAUTHORIZED.into_response();
    };
    let os = q.os.unwrap_or_else(|| "unknown".into());
    let _ = st.db.upsert_device(&q.device_id, &claims.sub, &q.name, &os);
    let tunnels = st.tunnels.clone();
    ws.on_upgrade(move |socket| tunnels.register_pc(q.device_id, claims.sub, socket))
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
    ws.on_upgrade(move |socket| tunnels.attach_client(device_id, claims.sub, socket))
}
