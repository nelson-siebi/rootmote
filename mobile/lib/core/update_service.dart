import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class UpdateService extends ChangeNotifier {
  static final UpdateService instance = UpdateService._();
  UpdateService._();

  static const _channel = MethodChannel('com.rootmote/files');
  static const _kDismissedTs = 'rm_dismissed_update_ts';

  bool _checking = false;
  bool _hasUpdate = false;
  bool _dismissed = false;
  bool _downloading = false;
  double _progress = 0;
  String _remoteVersion = '';
  String _remoteApkTs = '';
  String _downloadUrl = '';
  String _localVersion = '0.2.0';
  int _localBuild = 0;
  String? _error;

  bool get checking => _checking;
  bool get hasUpdate => _hasUpdate && !_dismissed;
  bool get updateAvailable => _hasUpdate;
  bool get downloading => _downloading;
  double get progress => _progress;
  String get remoteVersion => _remoteVersion;
  String get localVersion => _localVersion;
  int get localBuild => _localBuild;
  String? get error => _error;

  Future<void> checkForUpdates({
    String cloudUrl = 'https://rootmote.izyboost.site',
    bool manual = false,
  }) async {
    if (_checking || _downloading) return;
    _checking = true;
    _error = null;
    if (manual) _dismissed = false;
    notifyListeners();

    try {
      final info = await _channel.invokeMapMethod<String, dynamic>('getAppInfo');
      if (info != null) {
        _localVersion = (info['versionName'] ?? '0.2.0').toString();
        _localBuild = (info['versionCode'] as num?)?.toInt() ?? 0;
      }
      final lastUpdateMs = (info?['lastUpdateTimeMs'] as num?)?.toInt() ?? 0;
      final is64Bit = info?['is64Bit'] != false;

      final base = cloudUrl.trim().replaceAll(RegExp(r'/+$'), '');
      final res = await http
          .get(Uri.parse('$base/api/downloads'))
          .timeout(const Duration(seconds: 12));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        _remoteVersion = (data['version'] ?? '0.2.0').toString();
        final remoteBuild = (data['build_number'] as num?)?.toInt() ?? 0;
        _remoteApkTs = (data['apk_updated_at'] ?? '').toString();
        final updateKey = remoteBuild > 0 ? 'build:$remoteBuild' : _remoteApkTs;
        _downloadUrl = is64Bit
            ? (data['android_url'] ?? '').toString()
            : (data['android_32_url'] ?? data['android_url'] ?? '').toString();

        final prefs = await SharedPreferences.getInstance();
        final dismissedTs = prefs.getString(_kDismissedTs) ?? '';

        bool newer = false;
        if (remoteBuild > 0 && _localBuild > 0) {
          newer = remoteBuild > _localBuild;
        } else if (_remoteApkTs.isNotEmpty && lastUpdateMs > 0) {
          final remoteDt = DateTime.tryParse(_remoteApkTs);
          if (remoteDt != null) {
            newer =
                remoteDt.millisecondsSinceEpoch > lastUpdateMs + 120000;
          }
        }
        _hasUpdate = newer && _downloadUrl.isNotEmpty;
        if (!manual && updateKey.isNotEmpty && dismissedTs == updateKey) {
          _dismissed = true;
        }
        if (updateKey.isNotEmpty) {
          _remoteApkTs = updateKey;
        }
      }
    } catch (e) {
      if (manual) _error = 'Impossible de vérifier les mises à jour.';
    } finally {
      _checking = false;
      notifyListeners();
    }
  }

  Future<void> dismissBanner() async {
    _dismissed = true;
    if (_remoteApkTs.isNotEmpty) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kDismissedTs, _remoteApkTs);
    }
    notifyListeners();
  }

  Future<void> openDownloadInBrowser() async {
    if (_downloadUrl.isEmpty) return;
    try {
      await _channel.invokeMethod('openUrl', {'url': _downloadUrl});
    } catch (_) {}
  }

  Future<bool> downloadAndInstall() async {
    if (_downloading || _downloadUrl.isEmpty) return false;
    _downloading = true;
    _progress = 0;
    _error = null;
    notifyListeners();

    try {
      final dir = await getTemporaryDirectory();
      final outFile = File('${dir.path}/rootmote-update.apk');

      for (int attempt = 1; attempt <= 2; attempt++) {
        HttpClient? client;
        try {
          if (await outFile.exists()) await outFile.delete();
          client = HttpClient()
            ..connectionTimeout = const Duration(seconds: 30);
          final req = await client.getUrl(Uri.parse(_downloadUrl));
          final resp = await req.close().timeout(const Duration(seconds: 45));
          if (resp.statusCode != 200) {
            throw HttpException('HTTP ${resp.statusCode}');
          }

          final total = resp.contentLength;
          int received = 0;
          final sink = outFile.openWrite();
          await for (final chunk in resp) {
            sink.add(chunk);
            received += chunk.length;
            if (total > 0) {
              _progress = (received / total).clamp(0.0, 1.0);
              notifyListeners();
            }
          }
          await sink.flush();
          await sink.close();
          client.close(force: true);

          final ok = await _channel.invokeMethod<bool>('installApk', {
            'path': outFile.path,
          });
          if (ok != true) {
            _error =
                'Autorisez l’installation d’applications inconnues pour RootMote.';
            return false;
          }
          return true;
        } catch (e) {
          client?.close(force: true);
          if (attempt < 2) {
            await Future.delayed(const Duration(milliseconds: 1200));
            continue;
          }
          _error =
              'Connexion GitHub lente ou bloquée. Utilisez le bouton « Ouvrir dans le navigateur » ci-dessous.';
          return false;
        }
      }
      return false;
    } finally {
      _downloading = false;
      notifyListeners();
    }
  }
}
