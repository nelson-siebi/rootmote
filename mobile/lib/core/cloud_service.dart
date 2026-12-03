import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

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

  String _cloudUrl = 'http://192.168.100.159:8090';
  String? _token;
  String? _email;
  String? _displayName;
  bool _busy = false;
  String? _error;
  List<CloudDevice> _devices = [];

  String get cloudUrl => _cloudUrl;
  String? get token => _token;
  String? get email => _email;
  String? get displayName => _displayName;
  bool get isLoggedIn => _token != null && _token!.isNotEmpty;
  bool get isBusy => _busy;
  String? get error => _error;
  List<CloudDevice> get devices => _devices;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _cloudUrl = prefs.getString(_kUrl) ?? _cloudUrl;
    _token = prefs.getString(_kToken);
    _email = prefs.getString(_kEmail);
    _displayName = prefs.getString(_kName);
    notifyListeners();
    if (isLoggedIn) {
      await fetchDevices();
    }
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
        final user = data['user'] as Map<String, dynamic>;
        _token = data['token'] as String;
        _email = (user['email'] ?? '').toString();
        _displayName = (user['display_name'] ?? '').toString();

        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_kToken, _token!);
        await prefs.setString(_kEmail, _email!);
        await prefs.setString(_kName, _displayName!);

        _busy = false;
        notifyListeners();
        await fetchDevices();
        return true;
      } else {
        _error = (data['error'] ?? 'Erreur serveur (${res.statusCode})').toString();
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
      final res = await http.get(
        Uri.parse('$_cloudUrl/api/devices'),
        headers: {'Authorization': 'Bearer $_token'},
      ).timeout(const Duration(seconds: 6));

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
