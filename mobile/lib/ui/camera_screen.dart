import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/client.dart';
import '../core/media_bridge.dart';
import '../core/theme.dart';

enum _CamDirection { mobileToPc, pcToMobile }

class CameraScreen extends StatefulWidget {
  final RootMoteClient client;
  const CameraScreen({super.key, required this.client});

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen> {
  final _bridge = MobileMediaBridge.instance;

  _CamDirection _dir = _CamDirection.mobileToPc;

  // PC -> Mobile
  Uint8List? _pcCamFrame;
  bool _streamingPc = false;
  bool _fetchingPc = false;
  String? _pcError;
  Timer? _pcTimer;

  bool get _streamingMobile => _bridge.streamingMobileCamera;
  bool get _frontCam => _bridge.frontCam;
  bool get _torchOn => _bridge.torchOn;
  Uint8List? get _localPreview => _bridge.localCameraPreview;
  int get _framesSent => _bridge.mobileCameraFramesSent;

  @override
  void initState() {
    super.initState();
    _bridge.addListener(_onBridgeUpdate);
  }

  void _onBridgeUpdate() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    if (_streamingPc) {
      _stopPcCamera();
    } else {
      _pcTimer?.cancel();
    }
    _bridge.removeListener(_onBridgeUpdate);
    super.dispose();
  }

  Future<void> _startMobileCamera() async {
    final ok = await _bridge.startMobileCamera();
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Autorisez la caméra puis réessayez.')),
      );
    }
  }

  Future<void> _stopMobileCamera() async {
    await _bridge.stopMobileCamera();
  }

  Future<void> _flipCamera() => _bridge.toggleFrontCam();

  Future<void> _toggleTorch() => _bridge.toggleTorch();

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
    final wasStreaming = _streamingPc;
    _streamingPc = false;
    _pcTimer?.cancel();
    _pcTimer = null;
    if (wasStreaming && widget.client.isConnected) {
      unawaited(
        widget.client
            .callRpc(
              {'cmd': 'camera.stop_pc'},
              timeout: const Duration(seconds: 2),
            )
            .catchError((_) => <String, dynamic>{'ok': false}),
      );
    }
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
                      ? RootMoteTokens.signalOf(context).withValues(alpha: 0.6)
                      : RootMoteTokens.borderOf(context),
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
                  : Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.videocam_outlined,
                            size: 46,
                            color: RootMoteTokens.textMutedOf(context),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'Utilisez votre téléphone comme webcam HD pour PC / OBS.',
                            style: TextStyle(
                              fontSize: 13,
                              color: RootMoteTokens.textSecondaryOf(context),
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
              color: RootMoteTokens.surfaceOf(context),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: RootMoteTokens.borderOf(context)),
            ),
            child: Text(
              _streamingMobile
                  ? 'En direct ($_framesSent images) · OBS/VLC : http://127.0.0.1:9879/api/mobile_camera.mjpeg'
                  : 'URL sur votre PC : http://127.0.0.1:9879/camera',
              style: RootMoteTokens.tabular.copyWith(
                fontSize: 12,
                color: RootMoteTokens.signalOf(context),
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
                border: Border.all(color: RootMoteTokens.borderOf(context)),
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
                                : RootMoteTokens.textSecondaryOf(context),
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
