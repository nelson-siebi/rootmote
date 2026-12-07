import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class AdCampaign {
  final String id;
  final String title;
  final String subtitle;
  final String ctaLabel;
  final String targetUrl;
  final String placement;

  const AdCampaign({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.ctaLabel,
    required this.targetUrl,
    required this.placement,
  });

  factory AdCampaign.fromJson(Map<String, dynamic> j) => AdCampaign(
    id: (j['id'] ?? '').toString(),
    title: (j['title'] ?? '').toString(),
    subtitle: (j['subtitle'] ?? '').toString(),
    ctaLabel: (j['cta_label'] ?? 'Découvrir').toString(),
    targetUrl: (j['target_url'] ?? '/account').toString(),
    placement: (j['placement'] ?? 'banner').toString(),
  );
}

class PricingPlan {
  final String id;
  final String name;
  final int priceXof;
  final int durationDays;
  final String description;

  const PricingPlan({
    required this.id,
    required this.name,
    required this.priceXof,
    required this.durationDays,
    required this.description,
  });

  factory PricingPlan.fromJson(Map<String, dynamic> j) => PricingPlan(
    id: (j['id'] ?? '').toString(),
    name: (j['name'] ?? '').toString(),
    priceXof: (j['price_xof'] as num?)?.toInt() ?? 0,
    durationDays: (j['duration_days'] as num?)?.toInt() ?? 30,
    description: (j['description'] ?? '').toString(),
  );
}

class CloudDevice {
  final String id;
  final String name;
  final String os;
  final bool online;

  const CloudDevice({
    required this.id,
    required this.name,
    required this.os,
    required this.online,
  });

  factory CloudDevice.fromJson(Map<String, dynamic> j) => CloudDevice(
    id: (j['id'] ?? '').toString(),
    name: (j['name'] ?? 'PC').toString(),
    os: (j['os'] ?? 'unknown').toString(),
    online: j['online'] == true,
  );
}

class CloudService extends ChangeNotifier {
  static const _kUrl = 'rootmote_cloud_url';
  static const _kToken = 'rootmote_jwt_token';
  static const _kEmail = 'rootmote_user_email';
  static const _kName = 'rootmote_user_name';

  String _cloudUrl = 'https://rootmote.izyboost.site';
  String? _token;
  String? _email;
  String? _displayName;
  String _plan = 'free';
  bool _adsEnabled = true;
  String _adsBannerText =
      'Passez a RootMote Pro (2 000 FCFA/mois) : zero pub & priorite Internet.';
  bool _busy = false;
  bool _needsVerification = false;
  String? _pendingEmail;
  String? _error;
  List<CloudDevice> _devices = [];
  List<PricingPlan> _plans = [];
  List<AdCampaign> _ads = [];

  String get cloudUrl => _cloudUrl;
  String? get token => _token;
  String? get email => _email;
  String? get displayName => _displayName;
  String get plan => _plan;
  bool get isPro => _plan == 'pro';
  bool get adsEnabled => _adsEnabled && !isPro;
  String get adsBannerText => _adsBannerText;
  bool get isLoggedIn => _token != null && _token!.isNotEmpty;
  bool get isBusy => _busy;
  bool get needsVerification => _needsVerification;
  String? get pendingEmail => _pendingEmail;
  String? get error => _error;
  List<CloudDevice> get devices => _devices;
  List<PricingPlan> get plans => _plans;
  List<AdCampaign> get ads => _ads;
  AdCampaign? get activeAd => _ads.isNotEmpty ? _ads.first : null;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _cloudUrl = prefs.getString(_kUrl) ?? _cloudUrl;
    _token = prefs.getString(_kToken);
    _email = prefs.getString(_kEmail);
    _displayName = prefs.getString(_kName);
    notifyListeners();
    await fetchPublicConfigAndPlans();
    if (isLoggedIn) {
      await fetchDevices();
    }
  }

  Future<void> fetchPublicConfigAndPlans() async {
    try {
      final cfgRes = await http
          .get(Uri.parse('$_cloudUrl/api/public/config'))
          .timeout(const Duration(seconds: 5));
      if (cfgRes.statusCode == 200) {
        final j = jsonDecode(cfgRes.body) as Map<String, dynamic>;
        _adsEnabled = j['ads_enabled'] == true;
        final txt = (j['ads_banner_text'] ?? '').toString();
        if (txt.isNotEmpty) _adsBannerText = txt;
      }
      final pRes = await http
          .get(Uri.parse('$_cloudUrl/api/plans'))
          .timeout(const Duration(seconds: 5));
      if (pRes.statusCode == 200) {
        final raw = jsonDecode(pRes.body) as List<dynamic>;
        _plans = raw
            .map((e) => PricingPlan.fromJson(e as Map<String, dynamic>))
            .toList();
      }
      final adRes = await http
          .get(Uri.parse('$_cloudUrl/api/public/ads'))
          .timeout(const Duration(seconds: 5));
      if (adRes.statusCode == 200) {
        final aj = jsonDecode(adRes.body) as Map<String, dynamic>;
        _adsEnabled = aj['ads_enabled'] == true;
        final rawAds = (aj['ads'] as List<dynamic>?) ?? [];
        _ads = rawAds
            .map((e) => AdCampaign.fromJson(e as Map<String, dynamic>))
            .toList();
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> trackAdEvent(String adId, String event) async {
    try {
      await http
          .post(
            Uri.parse('$_cloudUrl/api/public/ads/$adId/track'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'event': event}),
          )
          .timeout(const Duration(seconds: 3));
    } catch (_) {}
  }

  Future<Map<String, dynamic>?> startNelsiusCheckout({
    required String planId,
    String? promoCode,
  }) async {
    if (!isLoggedIn) return null;
    _busy = true;
    _error = null;
    notifyListeners();
    try {
      final res = await http
          .post(
            Uri.parse('$_cloudUrl/api/billing/checkout'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $_token',
            },
            body: jsonEncode({
              'plan_id': planId,
              if (promoCode != null && promoCode.trim().isNotEmpty)
                'promo_code': promoCode.trim(),
            }),
          )
          .timeout(const Duration(seconds: 8));
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      _busy = false;
      if (res.statusCode == 200) {
        notifyListeners();
        return data;
      }
      _error = (data['error'] ?? 'Erreur Nelsius Pay').toString();
    } catch (e) {
      _busy = false;
      _error = 'Impossible de contacter Nelsius Pay : $e';
    }
    notifyListeners();
    return null;
  }

  Future<void> setCloudUrl(String url) async {
    _cloudUrl = url.trim().replaceAll(RegExp(r'/+$'), '');
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kUrl, _cloudUrl);
    notifyListeners();
  }

  Future<bool> register({
    required String email,
    required String password,
    required String displayName,
  }) async {
    return _authRequest(
      path: '/api/auth/register',
      body: {
        'email': email.trim(),
        'password': password,
        'display_name': displayName.trim(),
      },
    );
  }

  Future<bool> login({required String email, required String password}) async {
    return _authRequest(
      path: '/api/auth/login',
      body: {'email': email.trim(), 'password': password},
    );
  }

  Future<bool> verifyEmailCode(String code) async {
    if (_pendingEmail == null) return false;
    return _authRequest(
      path: '/api/auth/verify-email',
      body: {'email': _pendingEmail!, 'code': code.trim()},
    );
  }

  Future<void> resendVerificationCode() async {
    if (_pendingEmail == null) return;
    try {
      await http.post(
        Uri.parse('$_cloudUrl/api/auth/resend-code'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'email': _pendingEmail!}),
      );
    } catch (_) {}
  }

  Future<bool> forgotPassword(String email) async {
    try {
      final res = await http
          .post(
            Uri.parse('$_cloudUrl/api/auth/forgot-password'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'email': email.trim()}),
          )
          .timeout(const Duration(seconds: 8));
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  Future<bool> resetPassword({
    required String email,
    required String code,
    required String newPassword,
  }) async {
    _busy = true;
    _error = null;
    notifyListeners();
    try {
      final res = await http
          .post(
            Uri.parse('$_cloudUrl/api/auth/reset-password'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'email': email.trim(),
              'code': code.trim(),
              'new_password': newPassword,
            }),
          )
          .timeout(const Duration(seconds: 8));
      _busy = false;
      if (res.statusCode >= 200 && res.statusCode < 300) {
        notifyListeners();
        return true;
      }
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      _error = (data['error'] ?? 'Code invalide').toString();
    } catch (e) {
      _busy = false;
      _error = 'Erreur réseau : $e';
    }
    notifyListeners();
    return false;
  }

  Future<bool> _authRequest({
    required String path,
    required Map<String, dynamic> body,
  }) async {
    _busy = true;
    _error = null;
    notifyListeners();

    try {
      final res = await http
          .post(
            Uri.parse('$_cloudUrl$path'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 8));

      final data = jsonDecode(res.body) as Map<String, dynamic>;
      if (res.statusCode >= 200 && res.statusCode < 300) {
        if (data['needs_verification'] == true) {
          _needsVerification = true;
          _pendingEmail = (data['email'] ?? body['email'] ?? '').toString();
          _busy = false;
          notifyListeners();
          return false;
        }
        _needsVerification = false;
        _pendingEmail = null;
        final user = data['user'] as Map<String, dynamic>;
        _token = data['token'] as String;
        _email = (user['email'] ?? '').toString();
        _displayName = (user['display_name'] ?? '').toString();
        _plan = (user['plan'] ?? 'free').toString();

        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_kToken, _token!);
        await prefs.setString(_kEmail, _email!);
        await prefs.setString(_kName, _displayName!);

        _busy = false;
        notifyListeners();
        await fetchDevices();
        return true;
      } else {
        final msg = (data['error'] ?? 'Erreur serveur (${res.statusCode})')
            .toString();
        if (msg.contains('EMAIL_NOT_VERIFIED')) {
          _needsVerification = true;
          _pendingEmail = (body['email'] ?? '').toString();
          await resendVerificationCode();
        }
        _error = msg;
      }
    } catch (e) {
      _error = 'Serveur Cloud inaccessible ($_cloudUrl) : $e';
    }

    _busy = false;
    notifyListeners();
    return false;
  }

  Future<void> fetchDevices() async {
    if (!isLoggedIn) return;
    try {
      final res = await http
          .get(
            Uri.parse('$_cloudUrl/api/devices'),
            headers: {'Authorization': 'Bearer $_token'},
          )
          .timeout(const Duration(seconds: 6));

      if (res.statusCode == 200) {
        final raw = jsonDecode(res.body) as List<dynamic>;
        _devices = raw
            .map((e) => CloudDevice.fromJson(e as Map<String, dynamic>))
            .toList();
        notifyListeners();
      }
    } catch (_) {
      // Keep last known devices if offline
    }
  }

  Future<bool> updateDeviceAccess({
    required String deviceId,
    required String accessPin,
    required bool requirePin,
    required bool allowGuest,
  }) async {
    if (!isLoggedIn) return false;
    try {
      final res = await http
          .post(
            Uri.parse('$_cloudUrl/api/devices/$deviceId/access'),
            headers: {
              'Authorization': 'Bearer $_token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'access_pin': accessPin,
              'require_pin': requirePin,
              'allow_guest': allowGuest,
            }),
          )
          .timeout(const Duration(seconds: 6));
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Future<void> deleteDevice(String id) async {
    if (!isLoggedIn) return;
    try {
      await http.delete(
        Uri.parse('$_cloudUrl/api/devices/$id'),
        headers: {'Authorization': 'Bearer $_token'},
      );
      _devices.removeWhere((d) => d.id == id);
      notifyListeners();
    } catch (_) {}
  }

  Future<void> logout() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kToken);
    await prefs.remove(_kEmail);
    await prefs.remove(_kName);
    _token = null;
    _email = null;
    _displayName = null;
    _devices = [];
    _error = null;
    notifyListeners();
  }
}
