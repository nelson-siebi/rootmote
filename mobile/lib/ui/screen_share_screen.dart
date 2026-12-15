import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/client.dart';
import '../core/media_bridge.dart';
import '../core/theme.dart';
import 'remote_desktop_screen.dart';

enum _ShareDirection { pcToMobile, mobileToPc }

class ScreenShareScreen extends StatefulWidget {
  final RootMoteClient client;
  const ScreenShareScreen({super.key, required this.client});

  @override
  State<ScreenShareScreen> createState() => _ScreenShareScreenState();
}

class _ScreenShareScreenState extends State<ScreenShareScreen> {
  final _bridge = MobileMediaBridge.instance;

  _ShareDirection _dir = _ShareDirection.pcToMobile;

  // PC -> Mobile state
  Uint8List? _pcFrame;
  double _streamW = 16;
  double _streamH = 9;
  double _cursorNx = 0.5;
  double _cursorNy = 0.5;
  bool _cursorVisible = false;
  bool _streamingPc = false;
  int _quality = 55;
  int _maxWidth = 960;
  int _targetFps = 24;
  bool _directTouchMode = true;
  bool _landscape = false;
  int _consecutiveFailures = 0;
  String? _pcError;

  bool get _sharingMobile => _bridge.sharingMobileScreen;
  int get _mobileFramesSent => _bridge.mobileScreenFramesSent;
  String get _lastPcAction => _bridge.lastPcAction;

  @override
  void initState() {
    super.initState();
    if (widget.client.mode == TransportMode.internet) {
      _quality = 45;
      _maxWidth = 720;
      _targetFps = 10;
    }
    _bridge.addListener(_onBridgeUpdate);
    _startPcStream();
  }

  void _onBridgeUpdate() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _streamingPc = false;
    _bridge.removeListener(_onBridgeUpdate);
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    super.dispose();
  }

  void _startPcStream() {
    if (_streamingPc) return;
    _streamingPc = true;
    _pumpPcFrames();
  }

  void _stopPcStream() {
    _streamingPc = false;
  }

  Future<void> _pumpPcFrames() async {
    while (mounted && _streamingPc) {
      if (_dir == _ShareDirection.pcToMobile && widget.client.isConnected) {
        final sw = Stopwatch()..start();
        await _fetchPcFrame();
        final isNet = widget.client.mode == TransportMode.internet;
        final minFrameMs = (1000 / _targetFps).round().clamp(16, 300);
        final rttPad = isNet && sw.elapsedMilliseconds > 280
            ? (sw.elapsedMilliseconds * 0.25).round().clamp(40, 220)
            : 0;
        final waitMs = (minFrameMs - sw.elapsedMilliseconds + rttPad).clamp(8, 350);
        await Future.delayed(Duration(milliseconds: waitMs));
      } else {
        await Future.delayed(const Duration(milliseconds: 120));
      }
    }
  }

  Future<void> _fetchPcFrame() async {
    if (!widget.client.isConnected) return;
    try {
      final res = await widget.client.callRpc({
        'cmd': 'screen.capture',
        'quality': _quality,
        'max_width': _maxWidth,
      }, timeout: const Duration(seconds: 8));
      if (!mounted) return;
      if (res['ok'] == true) {
        final data = res['data'] as Map<String, dynamic>;
        final b64 = (data['jpeg_b64'] ?? '').toString();
        if (b64.isNotEmpty) {
          setState(() {
            _pcFrame = base64Decode(b64);
            widget.client.saveThumb(widget.client.currentThumbKey, _pcFrame!);
            _streamW = ((data['stream_w'] as num?)?.toDouble() ?? _streamW)
                .clamp(1, 8192);
            _streamH = ((data['stream_h'] as num?)?.toDouble() ?? _streamH)
                .clamp(1, 8192);
            if (data['cursor_nx'] is num && data['cursor_ny'] is num) {
              _cursorNx = (data['cursor_nx'] as num).toDouble().clamp(0.0, 1.0);
              _cursorNy = (data['cursor_ny'] as num).toDouble().clamp(0.0, 1.0);
              _cursorVisible = data['cursor_visible'] != false;
            }
            _pcError = null;
            _consecutiveFailures = 0;
          });
        }
      } else {
        _consecutiveFailures++;
        if (_consecutiveFailures >= 3 && _pcFrame == null) {
          setState(
            () => _pcError = (res['error'] ?? 'Capture indisponible').toString(),
          );
        }
      }
    } catch (e) {
      _consecutiveFailures++;
      if (mounted && _consecutiveFailures >= 3 && _pcFrame == null) {
        setState(() => _pcError = e.toString());
      }
    }
  }

  Future<void> _startMobileShare() async {
    final ok = await _bridge.startMobileScreen();
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Autorisation de capture d’écran refusée.'),
        ),
      );
    }
  }

  Future<void> _stopMobileShare() async {
    await _bridge.stopMobileScreen();
  }

  void _toggleOrientation() {
    setState(() => _landscape = !_landscape);
    if (_landscape) {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    }
  }

  void _sendTouch(Offset localPos, Size boxSize, String action) {
    if (boxSize.width <= 0 || boxSize.height <= 0) return;
    final nx = (localPos.dx / boxSize.width).clamp(0.0, 1.0);
    final ny = (localPos.dy / boxSize.height).clamp(0.0, 1.0);
    setState(() {
      _cursorNx = nx;
      _cursorNy = ny;
      _cursorVisible = true;
    });
    widget.client.callRpc({
      'cmd': 'screen.touch_abs',
      'nx': nx,
      'ny': ny,
      'action': action,
    });
  }

  void _openSettingsSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: RootMoteTokens.surfaceOf(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 26),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Qualité & Fluidité du flux PC',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  const Expanded(child: Text('Qualité JPEG')),
                  Text(
                    '$_quality %',
                    style: RootMoteTokens.tabular.copyWith(
                      color: RootMoteTokens.signal,
                    ),
                  ),
                ],
              ),
              Slider(
                value: _quality.toDouble(),
                min: 25,
                max: 85,
                divisions: 6,
                onChanged: (v) {
                  setModal(() => _quality = v.round());
                  setState(() {});
                },
              ),
              Row(
                children: [
                  const Expanded(child: Text('Images par seconde (FPS)')),
                  Text(
                    '$_targetFps FPS',
                    style: RootMoteTokens.tabular.copyWith(
                      color: RootMoteTokens.signal,
                    ),
                  ),
                ],
              ),
              Slider(
                value: _targetFps.toDouble(),
                min: 4,
                max: 20,
                divisions: 8,
                onChanged: (v) {
                  setModal(() => _targetFps = v.round());
                  if (_streamingPc) _startPcStream();
                },
              ),
              Row(
                children: [
                  const Expanded(child: Text('Résolution max')),
                  Text(
                    '${_maxWidth}px',
                    style: RootMoteTokens.tabular.copyWith(
                      color: RootMoteTokens.signal,
                    ),
                  ),
                ],
              ),
              Slider(
                value: _maxWidth.toDouble(),
                min: 480,
                max: 1120,
                divisions: 4,
                onChanged: (v) {
                  setModal(() => _maxWidth = v.round());
                  setState(() {});
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;

    return Scaffold(
      appBar: isLandscape
          ? null
          : AppBar(
              title: const Text('Partage d’écran'),
              actions: [
                if (_dir == _ShareDirection.pcToMobile) ...[
                  IconButton(
                    tooltip: 'Bureau Complet (Écran + Clavier + Souris)',
                    icon: const Icon(Icons.dashboard_customize_rounded),
                    onPressed: () {
                      _stopPcStream();
                      Navigator.of(context)
                          .push(
                            MaterialPageRoute(
                              builder: (_) =>
                                  RemoteDesktopScreen(client: widget.client),
                            ),
                          )
                          .then((_) {
                            if (mounted && _dir == _ShareDirection.pcToMobile) {
                              _startPcStream();
                            }
                          });
                    },
                  ),
                  IconButton(
                    tooltip: _directTouchMode
                        ? 'Mode Zoom'
                        : 'Mode Contrôle Tactile',
                    icon: Icon(
                      _directTouchMode
                          ? Icons.touch_app_rounded
                          : Icons.zoom_in_rounded,
                      color: _directTouchMode
                          ? RootMoteTokens.signalOf(context)
                          : RootMoteTokens.textSecondaryOf(context),
                    ),
                    onPressed: () =>
                        setState(() => _directTouchMode = !_directTouchMode),
                  ),
                  IconButton(
                    tooltip: _landscape ? 'Portrait' : 'Paysage',
                    icon: Icon(
                      _landscape
                          ? Icons.stay_current_portrait_rounded
                          : Icons.stay_current_landscape_rounded,
                    ),
                    onPressed: _toggleOrientation,
                  ),
                  IconButton(
                    tooltip: 'Qualité & FPS',
                    icon: const Icon(Icons.tune_rounded),
                    onPressed: _openSettingsSheet,
                  ),
                ],
              ],
            ),
      body: isLandscape && _dir == _ShareDirection.pcToMobile
          ? Stack(
              children: [
                Positioned.fill(child: _buildPcToMobileView()),
                Positioned(
                  top: 10,
                  right: 12,
                  child: SafeArea(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(24),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: Icon(
                              _directTouchMode
                                  ? Icons.touch_app_rounded
                                  : Icons.zoom_in_rounded,
                              color: _directTouchMode
                                  ? RootMoteTokens.signal
                                  : Colors.white,
                              size: 20,
                            ),
                            onPressed: () => setState(
                              () => _directTouchMode = !_directTouchMode,
                            ),
                          ),
                          IconButton(
                            icon: const Icon(
                              Icons.stay_current_portrait_rounded,
                              color: Colors.white,
                              size: 20,
                            ),
                            onPressed: _toggleOrientation,
                          ),
                          IconButton(
                            icon: const Icon(
                              Icons.tune_rounded,
                              color: Colors.white,
                              size: 20,
                            ),
                            onPressed: _openSettingsSheet,
                          ),
                          IconButton(
                            icon: const Icon(
                              Icons.close_rounded,
                              color: Colors.white,
                              size: 20,
                            ),
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            )
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                  child: SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<_ShareDirection>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(
                          value: _ShareDirection.pcToMobile,
                          icon: Icon(Icons.desktop_windows_rounded, size: 17),
                          label: Text('PC → Mobile'),
                        ),
                        ButtonSegment(
                          value: _ShareDirection.mobileToPc,
                          icon: Icon(Icons.smartphone_rounded, size: 17),
                          label: Text('Mobile → PC'),
                        ),
                      ],
                      selected: {_dir},
                      onSelectionChanged: (s) {
                        setState(() => _dir = s.first);
                        if (_dir == _ShareDirection.pcToMobile) {
                          _startPcStream();
                        } else {
                          _stopPcStream();
                        }
                      },
                    ),
                  ),
                ),
                Expanded(
                  child: _dir == _ShareDirection.pcToMobile
                      ? _buildPcToMobileView()
                      : _buildMobileToPcView(),
                ),
              ],
            ),
    );
  }

  Widget _buildPcToMobileView() {
    if (_pcError != null && _pcFrame == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _pcError!,
            textAlign: TextAlign.center,
            style: const TextStyle(color: RootMoteTokens.danger),
          ),
        ),
      );
    }
    if (_pcFrame == null) {
      return const Center(child: CircularProgressIndicator());
    }

    return Column(
      children: [
        Expanded(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: Colors.black,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: RootMoteTokens.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: Center(
              child: AspectRatio(
                aspectRatio: (_streamW / _streamH).clamp(0.3, 4.0),
                child: LayoutBuilder(
                  builder: (ctx, box) {
                    final imgWithCursor = Stack(
                      fit: StackFit.expand,
                      children: [
                        Image.memory(
                          _pcFrame!,
                          gaplessPlayback: true,
                          fit: BoxFit.fill,
                        ),
                        if (_cursorVisible)
                          Positioned(
                            left: (_cursorNx * box.maxWidth).clamp(
                              0.0,
                              (box.maxWidth - 4).clamp(0.0, double.infinity),
                            ),
                            top: (_cursorNy * box.maxHeight).clamp(
                              0.0,
                              (box.maxHeight - 4).clamp(0.0, double.infinity),
                            ),
                            child: const IgnorePointer(
                              child: CustomPaint(
                                size: Size(16, 22),
                                painter: PcCursorArrowPainter(),
                              ),
                            ),
                          ),
                      ],
                    );

                    return _directTouchMode
                        ? GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTapDown: (d) =>
                                _sendTouch(d.localPosition, box.biggest, 'left'),
                            onDoubleTapDown: (d) => _sendTouch(
                              d.localPosition,
                              box.biggest,
                              'double',
                            ),
                            onLongPressStart: (d) {
                              HapticFeedback.mediumImpact();
                              _sendTouch(
                                d.localPosition,
                                box.biggest,
                                'right',
                              );
                            },
                            onPanUpdate: (d) {
                              widget.client.sendMouseMove(
                                (d.delta.dx * 1.6).round(),
                                (d.delta.dy * 1.6).round(),
                              );
                            },
                            child: imgWithCursor,
                          )
                        : InteractiveViewer(
                            minScale: 1.0,
                            maxScale: 4.0,
                            child: imgWithCursor,
                          );
                  },
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _directTouchMode
                      ? 'Tap : Clic gauche · Double-tap : Ouvrir · Appui long : Clic droit'
                      : 'Pincez pour zoomer sur l’écran du PC',
                  style: const TextStyle(
                    fontSize: 11,
                    color: RootMoteTokens.textSecondary,
                  ),
                ),
              ),
              IconButton(
                tooltip: _streamingPc ? 'Pause' : 'Reprendre',
                icon: Icon(
                  _streamingPc
                      ? Icons.pause_circle_rounded
                      : Icons.play_circle_rounded,
                ),
                onPressed: () {
                  setState(() {
                    if (_streamingPc) {
                      _stopPcStream();
                    } else {
                      _startPcStream();
                    }
                  });
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMobileToPcView() {
    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: RootMoteTokens.surfaceOf(context),
            borderRadius: BorderRadius.circular(RootMoteTokens.radiusSurface),
            border: Border.all(
              color: _sharingMobile
                  ? RootMoteTokens.signal.withValues(alpha: 0.6)
                  : RootMoteTokens.borderOf(context),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    _sharingMobile
                        ? Icons.cast_connected_rounded
                        : Icons.cast_rounded,
                    color: RootMoteTokens.signal,
                    size: 28,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Diffuser mon téléphone sur le PC',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          _sharingMobile
                              ? 'Diffusion active ($_mobileFramesSent images envoyées)'
                              : 'Affichez tout votre écran Android sur votre PC.',
                          style: const TextStyle(
                            fontSize: 12,
                            color: RootMoteTokens.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: RootMoteTokens.bg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: RootMoteTokens.border),
                ),
                child: const Text(
                  'Ouvrez sur le PC : http://127.0.0.1:9879/mirror',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: RootMoteTokens.signal,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (_lastPcAction.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  _lastPcAction,
                  style: const TextStyle(
                    fontSize: 12,
                    color: RootMoteTokens.amber,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _sharingMobile
                      ? _stopMobileShare
                      : _startMobileShare,
                  icon: Icon(
                    _sharingMobile
                        ? Icons.stop_rounded
                        : Icons.play_arrow_rounded,
                  ),
                  label: Text(
                    _sharingMobile
                        ? 'Arrêter le partage'
                        : 'Démarrer le partage écran',
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
