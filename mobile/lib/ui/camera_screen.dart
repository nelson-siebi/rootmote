import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/client.dart';
import '../core/theme.dart';

enum _CamDirection { mobileToPc, pcToMobile }

class CameraScreen extends StatefulWidget {
  final RootMoteClient client;
  const CameraScreen({super.key, required this.client});

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen> {
  static const _camChannel = MethodChannel('com.rootmote/camera');

  _CamDirection _dir = _CamDirection.mobileToPc;

  // Mobile -> PC
  bool _streamingMobile = false;
  bool _sendingMobile = false;
  bool _frontCam = false;
  bool _torchOn = false;
  Uint8List? _localPreview;
  int _framesSent = 0;

  // PC -> Mobile
  Uint8List? _pcCamFrame;
  bool _streamingPc = false;
  bool _fetchingPc = false;
  String? _pcError;
  Timer? _pcTimer;

  @override
  void initState() {
    super.initState();
    _camChannel.setMethodCallHandler(_handleCamMethod);
  }

  @override
  void dispose() {
    _pcTimer?.cancel();
    _stopMobileCamera();
    super.dispose();
  }

  Future<dynamic> _handleCamMethod(MethodCall call) async {
    if (call.method == 'onFrame' && _streamingMobile) {
      final bytes = call.arguments as Uint8List?;
      if (bytes == null || bytes.isEmpty) return;
      if (mounted) {
        setState(() => _localPreview = bytes);
      }
      if (_sendingMobile || !widget.client.isConnected) return;
      _sendingMobile = true;
      try {
        final res = await widget.client.callRpc({
          'cmd': 'camera.push_mobile_frame',
          'jpeg_b64': base64Encode(bytes),
        }, timeout: const Duration(seconds: 4));
        if (mounted && res['ok'] == true) {
          setState(() => _framesSent++);
        }
      } finally {
        _sendingMobile = false;
      }
    }
  }

  Future<void> _startMobileCamera() async {
    final granted = await widget.client.requestCameraPermission();
    if (!granted) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Autorisez la caméra puis réessayez.')),
        );
      }
      return;
    }
    final ok = await _camChannel.invokeMethod<bool>('start', {
      'front': _frontCam,
      'torch': _torchOn,
    });
    if (ok == true && mounted) {
      setState(() {
        _streamingMobile = true;
        _framesSent = 0;
      });
    }
  }

  Future<void> _stopMobileCamera() async {
    if (!_streamingMobile) return;
    _streamingMobile = false;
    try {
      await _camChannel.invokeMethod('stop');
    } catch (_) {}
    if (mounted) setState(() {});
  }

  Future<void> _flipCamera() async {
    setState(() {
      _frontCam = !_frontCam;
      if (_frontCam) _torchOn = false;
    });
    if (_streamingMobile) {
      await _camChannel.invokeMethod('start', {
        'front': _frontCam,
        'torch': _torchOn,
      });
    }
  }

  Future<void> _toggleTorch() async {
    if (_frontCam) return;
    final next = !_torchOn;
    setState(() => _torchOn = next);
    if (_streamingMobile) {
      await _camChannel.invokeMethod('setTorch', {'torch': next});
    }
  }

  void _startPcCamera() {
    _pcTimer?.cancel();
    _streamingPc = true;
    _pcTimer = Timer.periodic(const Duration(milliseconds: 140), (_) {
      if (_dir == _CamDirection.pcToMobile && _streamingPc && !_fetchingPc) {
        _fetchPcCam();
      }
    });
  }

  void _stopPcCamera() {
    _streamingPc = false;
    _pcTimer?.cancel();
    _pcTimer = null;
  }

  Future<void> _fetchPcCam() async {
    if (!widget.client.isConnected) return;
    _fetchingPc = true;
    try {
      final res = await widget.client.callRpc({
        'cmd': 'camera.capture_pc',
        'quality': 55,
        'max_width': 640,
      }, timeout: const Duration(seconds: 5));
      if (!mounted) return;
      if (res['ok'] == true) {
        final b64 = ((res['data'] as Map<String, dynamic>)['jpeg_b64'] ?? '')
            .toString();
        if (b64.isNotEmpty) {
          setState(() {
            _pcCamFrame = base64Decode(b64);
            _pcError = null;
          });
        }
      } else {
        setState(
          () =>
              _pcError = (res['error'] ?? 'Webcam PC indisponible').toString(),
        );
      }
    } finally {
      _fetchingPc = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Caméra Live'),
        actions: [
          if (_dir == _CamDirection.mobileToPc) ...[
            IconButton(
              tooltip: 'Changer de caméra',
              icon: const Icon(Icons.cameraswitch_rounded),
              onPressed: _flipCamera,
            ),
            if (!_frontCam)
              IconButton(
                tooltip: 'Flash / Torche',
                icon: Icon(
                  _torchOn ? Icons.flash_on_rounded : Icons.flash_off_rounded,
                  color: _torchOn ? RootMoteTokens.amber : null,
                ),
                onPressed: _toggleTorch,
              ),
          ],
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<_CamDirection>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(
                    value: _CamDirection.mobileToPc,
                    icon: Icon(Icons.smartphone_rounded, size: 17),
                    label: Text('Téléphone → PC'),
                  ),
                  ButtonSegment(
                    value: _CamDirection.pcToMobile,
                    icon: Icon(Icons.videocam_rounded, size: 17),
                    label: Text('Webcam PC → Mobile'),
                  ),
                ],
                selected: {_dir},
                onSelectionChanged: (s) {
                  setState(() => _dir = s.first);
                  if (_dir == _CamDirection.pcToMobile) {
                    _stopMobileCamera();
                    _startPcCamera();
                  } else {
                    _stopPcCamera();
                  }
                },
              ),
            ),
          ),
          Expanded(
            child: _dir == _CamDirection.mobileToPc
                ? _buildMobileToPc()
                : _buildPcToMobile(),
          ),
        ],
      ),
    );
  }

  Widget _buildMobileToPc() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
      child: Column(
        children: [
          Expanded(
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: Colors.black,
                borderRadius: BorderRadius.circular(
                  RootMoteTokens.radiusSurface,
                ),
                border: Border.all(
                  color: _streamingMobile
                      ? RootMoteTokens.signal.withValues(alpha: 0.6)
                      : RootMoteTokens.border,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: _localPreview != null
                  ? RotatedBox(
                      quarterTurns: _frontCam ? 3 : 1,
                      child: Image.memory(
                        _localPreview!,
                        gaplessPlayback: true,
                        fit: BoxFit.contain,
                      ),
                    )
                  : const Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.videocam_outlined,
                            size: 46,
                            color: RootMoteTokens.textMuted,
                          ),
                          SizedBox(height: 10),
                          Text(
                            'Utilisez votre téléphone comme webcam HD pour PC / OBS.',
                            style: TextStyle(
                              fontSize: 13,
                              color: RootMoteTokens.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: RootMoteTokens.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: RootMoteTokens.border),
            ),
            child: Text(
              _streamingMobile
                  ? 'En direct ($_framesSent images) · OBS/VLC : http://127.0.0.1:9879/api/mobile_camera.mjpeg'
                  : 'URL sur votre PC : http://127.0.0.1:9879/camera',
              style: RootMoteTokens.tabular.copyWith(
                fontSize: 12,
                color: RootMoteTokens.signal,
              ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _streamingMobile
                  ? _stopMobileCamera
                  : _startMobileCamera,
              icon: Icon(
                _streamingMobile ? Icons.stop_rounded : Icons.videocam_rounded,
              ),
              label: Text(
                _streamingMobile
                    ? 'Arrêter la caméra'
                    : 'Démarrer la webcam mobile',
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPcToMobile() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
      child: Column(
        children: [
          Expanded(
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: Colors.black,
                borderRadius: BorderRadius.circular(
                  RootMoteTokens.radiusSurface,
                ),
                border: Border.all(color: RootMoteTokens.border),
              ),
              clipBehavior: Clip.antiAlias,
              child: _pcCamFrame != null
                  ? Image.memory(
                      _pcCamFrame!,
                      gaplessPlayback: true,
                      fit: BoxFit.contain,
                    )
                  : Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          _pcError ?? 'Connexion à la webcam du PC...',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: _pcError != null
                                ? RootMoteTokens.danger
                                : RootMoteTokens.textSecondary,
                          ),
                        ),
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.tonalIcon(
              onPressed: () {
                setState(() {
                  if (_streamingPc) {
                    _stopPcCamera();
                  } else {
                    _startPcCamera();
                  }
                });
              },
              icon: Icon(
                _streamingPc ? Icons.pause_rounded : Icons.play_arrow_rounded,
              ),
              label: Text(
                _streamingPc ? 'Mettre en pause' : 'Reprendre la webcam PC',
              ),
            ),
          ),
        ],
      ),
    );
  }
}
