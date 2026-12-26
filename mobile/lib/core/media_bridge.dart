import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'client.dart';

/// Persistent background media controller (survives tab switches and app minimization).
class MobileMediaBridge extends ChangeNotifier {
  static final MobileMediaBridge instance = MobileMediaBridge._();
  MobileMediaBridge._();

  static const _screenChannel = MethodChannel('com.rootmote/screen');
  static const _camChannel = MethodChannel('com.rootmote/camera');
  final http.Client _http = http.Client();

  RootMoteClient? _client;
  Timer? _pollTimer;
  bool _initialized = false;

  // Mobile Screen -> PC
  bool sharingMobileScreen = false;
  bool _sendingScreenFrame = false;
  int mobileScreenFramesSent = 0;
  String lastPcAction = '';

  // Mobile Camera -> PC
  bool streamingMobileCamera = false;
  bool _sendingCamFrame = false;
  bool _autoStartedCamera = false;
  bool _autoStartedScreen = false;
  bool _screenPromptInFlight = false;
  bool _camPromptInFlight = false;
  bool _userDeclinedScreenReq = false;
  bool _userDeclinedCamReq = false;
  bool frontCam = false;
  bool torchOn = false;
  Uint8List? localCameraPreview;
  int mobileCameraFramesSent = 0;

  void attach(RootMoteClient client) {
    _client = client;
    if (!_initialized) {
      _initialized = true;
      _screenChannel.setMethodCallHandler(_handleScreenMethod);
      _camChannel.setMethodCallHandler(_handleCamMethod);
      unawaited(_syncScreenRunningState());
    }
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(milliseconds: 2500), (_) {
      _pollRemoteRequests();
    });
  }

  Future<void> _syncScreenRunningState() async {
    try {
      final running = await _screenChannel.invokeMethod<bool>('isRunning');
      if (running == true && !sharingMobileScreen) {
        sharingMobileScreen = true;
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> _pollRemoteRequests() async {
    final c = _client;
    if (c == null || !c.isConnected) return;
    try {
      final res = await c.callRpc(
        {'cmd': 'media.poll_requests'},
        timeout: const Duration(seconds: 2),
      );
      if (res['ok'] != true) return;
      final data = res['data'] as Map<String, dynamic>;

      final reqCam = data['req_camera'] == true;
      if (!reqCam) {
        _userDeclinedCamReq = false;
        if (streamingMobileCamera && _autoStartedCamera) {
          _autoStartedCamera = false;
          await stopMobileCamera();
        }
      } else if (!streamingMobileCamera &&
          !_camPromptInFlight &&
          !_userDeclinedCamReq) {
        _camPromptInFlight = true;
        try {
          final ok = await startMobileCamera(autoTriggered: true);
          if (ok) {
            _autoStartedCamera = true;
          } else {
            _userDeclinedCamReq = true;
          }
        } finally {
          _camPromptInFlight = false;
        }
      }

      final reqScreen = data['req_screen'] == true;
      if (!reqScreen) {
        _userDeclinedScreenReq = false;
        if (sharingMobileScreen && _autoStartedScreen) {
          _autoStartedScreen = false;
          await stopMobileScreen();
        }
      } else if (!sharingMobileScreen &&
          !_screenPromptInFlight &&
          !_userDeclinedScreenReq) {
        _screenPromptInFlight = true;
        try {
          final ok = await startMobileScreen();
          if (ok) {
            _autoStartedScreen = true;
          } else {
            _userDeclinedScreenReq = true;
          }
        } finally {
          _screenPromptInFlight = false;
        }
      }
    } catch (_) {}
  }

  void _applyPcEvents(List<dynamic> events) {
    if (events.isNotEmpty) {
      final ev = events.last as Map<String, dynamic>;
      lastPcAction = 'Action PC : ${ev['kind']} (${ev['nx']}, ${ev['ny']})';
    }
  }

  Future<dynamic> _handleScreenMethod(MethodCall call) async {
    if (call.method == 'onStopped') {
      sharingMobileScreen = false;
      _autoStartedScreen = false;
      notifyListeners();
      return;
    }
    final c = _client;
    if (call.method == 'onFrame' &&
        sharingMobileScreen &&
        !_sendingScreenFrame &&
        c != null &&
        c.isConnected) {
      final bytes = call.arguments as Uint8List?;
      if (bytes == null || bytes.isEmpty) return;
      _sendingScreenFrame = true;
      try {
        // Fast binary path on Wi-Fi (no Base64, no 64KB u16 RPC frame limit)
        final host = c.connectedHost;
        if (c.mode == TransportMode.wifi && host != null && host.isNotEmpty) {
          try {
            final uri = Uri.parse('http://$host:9880/mobile_screen.jpg');
            final resp = await _http
                .post(
                  uri,
                  headers: {
                    'Content-Type': 'image/jpeg',
                    'X-RootMote-Pin': '${c.connectedPin}',
                  },
                  body: bytes,
                )
                .timeout(const Duration(seconds: 4));
            if (resp.statusCode == 200) {
              mobileScreenFramesSent++;
              try {
                final data = jsonDecode(resp.body) as Map<String, dynamic>;
                _applyPcEvents((data['events'] as List<dynamic>?) ?? []);
              } catch (_) {}
              notifyListeners();
              return;
            }
          } catch (_) {
            // Fall through to RPC if port 9880 is unreachable
          }
        }
        // RPC fallback only accepts payloads under the 65535-byte u16 frame limit
        if (bytes.length > 44000) {
          return;
        }
        final res = await c.callRpc({
          'cmd': 'screen.push_mobile_frame',
          'jpeg_b64': base64Encode(bytes),
        }, timeout: const Duration(seconds: 4));
        if (res['ok'] == true) {
          mobileScreenFramesSent++;
          final events =
              ((res['data'] as Map<String, dynamic>)['events']
                  as List<dynamic>?) ??
              [];
          _applyPcEvents(events);
          notifyListeners();
        }
      } catch (_) {
      } finally {
        _sendingScreenFrame = false;
      }
    }
  }

  Future<dynamic> _handleCamMethod(MethodCall call) async {
    final c = _client;
    if (call.method == 'onFrame' && streamingMobileCamera) {
      final bytes = call.arguments as Uint8List?;
      if (bytes == null || bytes.isEmpty) return;
      localCameraPreview = bytes;
      notifyListeners();
      if (_sendingCamFrame || c == null || !c.isConnected) return;
      _sendingCamFrame = true;
      try {
        // Fast binary path on Wi-Fi (no Base64, no 64KB u16 RPC frame limit)
        final host = c.connectedHost;
        if (c.mode == TransportMode.wifi && host != null && host.isNotEmpty) {
          try {
            final uri = Uri.parse('http://$host:9880/mobile_camera.jpg');
            final resp = await _http
                .post(
                  uri,
                  headers: {
                    'Content-Type': 'image/jpeg',
                    'X-RootMote-Pin': '${c.connectedPin}',
                  },
                  body: bytes,
                )
                .timeout(const Duration(seconds: 4));
            if (resp.statusCode == 200) {
              mobileCameraFramesSent++;
              notifyListeners();
              return;
            }
          } catch (_) {
            // Fall through to RPC if port 9880 is unreachable
          }
        }
        // RPC fallback only accepts payloads under the 65535-byte u16 frame limit
        if (bytes.length > 44000) {
          return;
        }
        final res = await c.callRpc({
          'cmd': 'camera.push_mobile_frame',
          'jpeg_b64': base64Encode(bytes),
        }, timeout: const Duration(seconds: 4));
        if (res['ok'] == true) {
          mobileCameraFramesSent++;
          notifyListeners();
        }
      } catch (_) {
      } finally {
        _sendingCamFrame = false;
      }
    }
  }

  Future<bool> startMobileScreen({
    int quality = 72,
    int maxWidth = 960,
    int targetFps = 20,
  }) async {
    try {
      await configureMobileScreen(
        quality: quality,
        maxWidth: maxWidth,
        targetFps: targetFps,
      );
      final ok = await _screenChannel.invokeMethod<bool>('start');
      if (ok == true) {
        sharingMobileScreen = true;
        mobileScreenFramesSent = 0;
        notifyListeners();
        return true;
      }
    } catch (_) {}
    return false;
  }

  Future<void> configureMobileScreen({
    required int quality,
    required int maxWidth,
    required int targetFps,
  }) async {
    final minFrameMs = (1000 / targetFps.clamp(4, 30)).round().clamp(33, 250);
    try {
      await _screenChannel.invokeMethod('configure', {
        'quality': quality.clamp(30, 95),
        'maxWidth': maxWidth.clamp(360, 1440),
        'minFrameMs': minFrameMs,
      });
    } catch (_) {}
  }

  Future<void> stopMobileScreen() async {
    sharingMobileScreen = false;
    try {
      await _screenChannel.invokeMethod('stop');
    } catch (_) {}
    notifyListeners();
  }

  Future<bool> startMobileCamera({bool autoTriggered = false}) async {
    final c = _client;
    if (c == null) return false;
    final granted = await c.requestCameraPermission();
    if (!granted) return false;
    try {
      final ok = await _camChannel.invokeMethod<bool>('start', {
        'front': frontCam,
        'torch': torchOn,
      });
      if (ok == true) {
        streamingMobileCamera = true;
        _autoStartedCamera = autoTriggered;
        mobileCameraFramesSent = 0;
        notifyListeners();
        return true;
      }
    } catch (_) {}
    return false;
  }

  Future<void> stopMobileCamera() async {
    streamingMobileCamera = false;
    _autoStartedCamera = false;
    localCameraPreview = null;
    try {
      await _camChannel.invokeMethod('stop');
    } catch (_) {}
    notifyListeners();
  }

  Future<void> toggleFrontCam() async {
    frontCam = !frontCam;
    if (frontCam) torchOn = false;
    if (streamingMobileCamera) {
      await stopMobileCamera();
      await startMobileCamera();
    } else {
      notifyListeners();
    }
  }

  Future<void> toggleTorch() async {
    if (frontCam) return;
    torchOn = !torchOn;
    if (streamingMobileCamera) {
      try {
        await _camChannel.invokeMethod('setTorch', {'torch': torchOn});
      } catch (_) {}
    }
    notifyListeners();
  }
}
