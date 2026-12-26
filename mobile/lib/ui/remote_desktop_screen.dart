import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/client.dart';
import '../core/protocol.dart';
import '../core/theme.dart';
import 'keyboard_screen.dart';

/// Paints a crisp Windows-style mouse pointer arrow over the PC screen feed.
class PcCursorArrowPainter extends CustomPainter {
  const PcCursorArrowPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(0, 18)
      ..lineTo(4.5, 13.8)
      ..lineTo(7.8, 20.5)
      ..lineTo(10.5, 19.2)
      ..lineTo(7.2, 12.6)
      ..lineTo(13.2, 12.6)
      ..close();

    final outline = Paint()
      ..color = Colors.black
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeJoin = StrokeJoin.round;

    final fill = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;

    canvas.drawPath(path, outline);
    canvas.drawPath(path, fill);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class RemoteDesktopScreen extends StatefulWidget {
  final RootMoteClient client;
  const RemoteDesktopScreen({super.key, required this.client});

  @override
  State<RemoteDesktopScreen> createState() => _RemoteDesktopScreenState();
}

class _RemoteDesktopScreenState extends State<RemoteDesktopScreen> {
  Uint8List? _pcFrame;
  double _streamW = 16;
  double _streamH = 9;
  double _cursorNx = 0.5;
  double _cursorNy = 0.5;
  bool _cursorVisible = false;
  bool _streaming = true;
  bool _directTouch = true;
  bool _landscape = false;
  bool _showSidePanel = true;
  int _quality = 55;
  int _maxWidth = 960;
  int _targetFps = 18;
  int _consecutiveFailures = 0;
  String? _error;

  int _controlTab = 0; // 0: Souris, 1: Clavier, 2: Actions
  bool _dragLocked = false;
  bool _ctrlMod = false;
  bool _altMod = false;
  bool _shiftMod = false;
  bool _winMod = false;

  final TextEditingController _textCtrl = TextEditingController();
  final FocusNode _textFocus = FocusNode();
  String _prevText = '';

  @override
  void initState() {
    super.initState();
    if (widget.client.mode == TransportMode.internet) {
      _quality = 45;
      _maxWidth = 720;
      _targetFps = 10;
    }
    _pumpFrames();
  }

  @override
  void dispose() {
    _streaming = false;
    _releaseAllModifiers();
    if (_dragLocked) {
      widget.client.sendMouseButton(MouseBtn.left, false);
    }
    _textCtrl.dispose();
    _textFocus.dispose();
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    super.dispose();
  }

  void _releaseAllModifiers() {
    if (_ctrlMod) widget.client.sendKeyEvent(0x11, false);
    if (_altMod) widget.client.sendKeyEvent(0x12, false);
    if (_shiftMod) widget.client.sendKeyEvent(0x10, false);
    if (_winMod) widget.client.sendKeyEvent(0x5B, false);
    _ctrlMod = false;
    _altMod = false;
    _shiftMod = false;
    _winMod = false;
  }

  Future<void> _pumpFrames() async {
    while (mounted && _streaming) {
      if (widget.client.isConnected) {
        final sw = Stopwatch()..start();
        await _fetchFrame();
        final isNet = widget.client.mode == TransportMode.internet;
        final minMs = (1000 / _targetFps).round().clamp(16, 300);
        final rttPad = isNet && sw.elapsedMilliseconds > 280
            ? (sw.elapsedMilliseconds * 0.25).round().clamp(40, 220)
            : 0;
        final waitMs = (minMs - sw.elapsedMilliseconds + rttPad).clamp(8, 350);
        await Future.delayed(Duration(milliseconds: waitMs));
      } else {
        await Future.delayed(const Duration(milliseconds: 140));
      }
    }
  }

  Future<void> _fetchFrame() async {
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
            _error = null;
            _consecutiveFailures = 0;
          });
        }
      } else {
        _consecutiveFailures++;
        if (_consecutiveFailures >= 3 && _pcFrame == null) {
          setState(
            () => _error = (res['error'] ?? 'Capture indisponible').toString(),
          );
        }
      }
    } catch (e) {
      _consecutiveFailures++;
      if (mounted && _consecutiveFailures >= 3 && _pcFrame == null) {
        setState(() => _error = e.toString());
      }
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

  void _toggleModifier(String mod) {
    setState(() {
      switch (mod) {
        case 'ctrl':
          _ctrlMod = !_ctrlMod;
          widget.client.sendKeyEvent(0x11, _ctrlMod);
          break;
        case 'alt':
          _altMod = !_altMod;
          widget.client.sendKeyEvent(0x12, _altMod);
          break;
        case 'shift':
          _shiftMod = !_shiftMod;
          widget.client.sendKeyEvent(0x10, _shiftMod);
          break;
        case 'win':
          _winMod = !_winMod;
          widget.client.sendKeyEvent(0x5B, _winMod);
          break;
      }
    });
  }

  void _tapKeyWithMods(int vk) {
    HapticFeedback.selectionClick();
    widget.client.sendKeyTap(vk);
    if (_ctrlMod || _altMod || _shiftMod || _winMod) {
      setState(_releaseAllModifiers);
    }
  }

  void _sendCombo(List<int> mods, int vk) {
    HapticFeedback.lightImpact();
    for (final m in mods) {
      widget.client.sendKeyEvent(m, true);
    }
    widget.client.sendKeyTap(vk);
    for (final m in mods.reversed) {
      widget.client.sendKeyEvent(m, false);
    }
  }

  void _onLiveTextChanged(String val) {
    if (val.length > _prevText.length && val.startsWith(_prevText)) {
      final delta = val.substring(_prevText.length);
      if (delta.isNotEmpty) {
        widget.client.sendText(delta);
      }
    } else if (val.length < _prevText.length && _prevText.startsWith(val)) {
      final deleted = _prevText.length - val.length;
      for (int i = 0; i < deleted; i++) {
        widget.client.sendKeyTap(0x08);
      }
    } else if (val != _prevText) {
      for (int i = 0; i < _prevText.length; i++) {
        widget.client.sendKeyTap(0x08);
      }
      if (val.isNotEmpty) {
        widget.client.sendText(val);
      }
    }
    _prevText = val;
  }

  void _openQualitySheet() {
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
                'Qualité du Bureau distant',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Expanded(child: Text('Qualité JPEG')),
                  Text('$_quality %', style: RootMoteTokens.tabular),
                ],
              ),
              Slider(
                value: _quality.toDouble(),
                min: 25,
                max: 80,
                divisions: 5,
                onChanged: (v) {
                  setModal(() => _quality = v.round());
                  setState(() {});
                },
              ),
              Row(
                children: [
                  const Expanded(child: Text('Fluidité (FPS)')),
                  Text('$_targetFps FPS', style: RootMoteTokens.tabular),
                ],
              ),
              Slider(
                value: _targetFps.toDouble(),
                min: 4,
                max: 24,
                divisions: 10,
                onChanged: (v) {
                  setModal(() => _targetFps = v.round());
                  setState(() {});
                },
              ),
              Row(
                children: [
                  const Expanded(child: Text('Largeur max')),
                  Text('${_maxWidth}px', style: RootMoteTokens.tabular),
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

  Widget _buildScreenViewport() {
    if (_error != null && _pcFrame == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.desktop_access_disabled_rounded,
                size: 40,
                color: RootMoteTokens.danger,
              ),
              const SizedBox(height: 10),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: RootMoteTokens.danger),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _fetchFrame,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Réessayer'),
              ),
            ],
          ),
        ),
      );
    }
    if (_pcFrame == null) {
      return const Center(child: CircularProgressIndicator());
    }

    final aspect = (_streamW / _streamH).clamp(0.3, 4.0);

    Widget buildFittedScreen() {
      return Center(
        child: AspectRatio(
          aspectRatio: aspect,
          child: LayoutBuilder(
            builder: (ctx, box) {
              final imgStack = Stack(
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

              if (!_directTouch) return imgStack;
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) => _sendTouch(d.localPosition, box.biggest, 'left'),
                onDoubleTapDown: (d) =>
                    _sendTouch(d.localPosition, box.biggest, 'double'),
                onLongPressStart: (d) {
                  HapticFeedback.mediumImpact();
                  _sendTouch(d.localPosition, box.biggest, 'right');
                },
                onPanUpdate: (d) {
                  widget.client.sendMouseMove(
                    (d.delta.dx * 1.6).round(),
                    (d.delta.dy * 1.6).round(),
                  );
                },
                child: imgStack,
              );
            },
          ),
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: Colors.black,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: RootMoteTokens.borderOf(context)),
      ),
      clipBehavior: Clip.antiAlias,
      child: _directTouch
          ? buildFittedScreen()
          : InteractiveViewer(
              minScale: 1.0,
              maxScale: 4.0,
              child: buildFittedScreen(),
            ),
    );
  }

  Widget _buildMousePanel() {
    final surfaceRaised = RootMoteTokens.surfaceRaisedOf(context);
    final border = RootMoteTokens.borderOf(context);
    return Column(
      children: [
        Expanded(
          child: Row(
            children: [
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanUpdate: (d) {
                    widget.client.sendMouseMove(
                      (d.delta.dx * 1.8).round(),
                      (d.delta.dy * 1.8).round(),
                    );
                  },
                  onTap: () {
                    HapticFeedback.selectionClick();
                    widget.client.sendMouseButton(MouseBtn.left, true);
                    widget.client.sendMouseButton(MouseBtn.left, false);
                  },
                  onDoubleTap: () {
                    widget.client.sendMouseButton(MouseBtn.left, true);
                    widget.client.sendMouseButton(MouseBtn.left, false);
                    Future.delayed(const Duration(milliseconds: 55), () {
                      widget.client.sendMouseButton(MouseBtn.left, true);
                      widget.client.sendMouseButton(MouseBtn.left, false);
                    });
                  },
                  onLongPress: () {
                    HapticFeedback.mediumImpact();
                    widget.client.sendMouseButton(MouseBtn.right, true);
                    widget.client.sendMouseButton(MouseBtn.right, false);
                  },
                  child: Container(
                    decoration: BoxDecoration(
                      color: surfaceRaised,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: border),
                    ),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.mouse_rounded,
                            size: 26,
                            color: RootMoteTokens.signalOf(context),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Pavé tactile (Tap = Clic G · Appui long = Clic D)',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 11,
                              color: RootMoteTokens.textSecondaryOf(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // Vertical scroll strip
              Container(
                width: 44,
                decoration: BoxDecoration(
                  color: surfaceRaised,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: border),
                ),
                child: Column(
                  children: [
                    Expanded(
                      child: InkWell(
                        onTap: () => widget.client.sendMouseScroll(0, 3),
                        child: const Center(
                          child: Icon(Icons.keyboard_arrow_up_rounded),
                        ),
                      ),
                    ),
                    Divider(height: 1, color: border),
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 2),
                      child: Text('↕', style: TextStyle(fontSize: 11)),
                    ),
                    Divider(height: 1, color: border),
                    Expanded(
                      child: InkWell(
                        onTap: () => widget.client.sendMouseScroll(0, -3),
                        child: const Center(
                          child: Icon(Icons.keyboard_arrow_down_rounded),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              flex: 2,
              child: FilledButton(
                onPressed: () {
                  HapticFeedback.selectionClick();
                  widget.client.sendMouseButton(MouseBtn.left, true);
                  widget.client.sendMouseButton(MouseBtn.left, false);
                },
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                child: const Text('Clic Gauche'),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: OutlinedButton(
                onPressed: () {
                  setState(() => _dragLocked = !_dragLocked);
                  widget.client.sendMouseButton(MouseBtn.left, _dragLocked);
                },
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  backgroundColor: _dragLocked
                      ? RootMoteTokens.signalOf(context).withValues(alpha: 0.18)
                      : null,
                ),
                child: Text(_dragLocked ? 'Glisser ✓' : 'Glisser'),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              flex: 2,
              child: OutlinedButton(
                onPressed: () {
                  HapticFeedback.mediumImpact();
                  widget.client.sendMouseButton(MouseBtn.right, true);
                  widget.client.sendMouseButton(MouseBtn.right, false);
                },
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                child: const Text('Clic Droit'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildKeyboardPanel() {
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _textCtrl,
                focusNode: _textFocus,
                onChanged: _onLiveTextChanged,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: 'Taper ici pour écrire sur le PC…',
                  prefixIcon: const Icon(Icons.keyboard_rounded, size: 18),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.clear_rounded, size: 16),
                    onPressed: () {
                      _textCtrl.clear();
                      _prevText = '';
                    },
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            IconButton.filledTonal(
              tooltip: 'Clavier complet plein écran',
              icon: const Icon(Icons.open_in_full_rounded, size: 18),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => KeyboardScreen(client: widget.client),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            _ModChip('Ctrl', _ctrlMod, () => _toggleModifier('ctrl')),
            _ModChip('Alt', _altMod, () => _toggleModifier('alt')),
            _ModChip('Shift', _shiftMod, () => _toggleModifier('shift')),
            _ModChip('Win', _winMod, () => _toggleModifier('win')),
            _KeyActionChip('Échap', () => _tapKeyWithMods(0x1B)),
            _KeyActionChip('Tab', () => _tapKeyWithMods(0x09)),
            _KeyActionChip('Retour', () => _tapKeyWithMods(0x08)),
            _KeyActionChip('Suppr', () => _tapKeyWithMods(0x2E)),
            _KeyActionChip('Espace', () => _tapKeyWithMods(0x20)),
            _KeyActionChip('Entrée', () => _tapKeyWithMods(0x0D)),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _KeyActionChip('←', () => _tapKeyWithMods(0x25)),
            _KeyActionChip('↑', () => _tapKeyWithMods(0x26)),
            _KeyActionChip('↓', () => _tapKeyWithMods(0x28)),
            _KeyActionChip('→', () => _tapKeyWithMods(0x27)),
            _KeyActionChip('Début', () => _tapKeyWithMods(0x24)),
            _KeyActionChip('Fin', () => _tapKeyWithMods(0x23)),
          ],
        ),
      ],
    );
  }

  Widget _buildActionsPanel() {
    return GridView.count(
      crossAxisCount: _landscape ? 2 : 3,
      mainAxisSpacing: 6,
      crossAxisSpacing: 6,
      childAspectRatio: _landscape ? 2.5 : 2.3,
      children: [
        _QuickActionTile('Copier', Icons.copy_rounded, () => _sendCombo([0x11], 0x43)),
        _QuickActionTile('Coller', Icons.paste_rounded, () => _sendCombo([0x11], 0x56)),
        _QuickActionTile('Annuler', Icons.undo_rounded, () => _sendCombo([0x11], 0x5A)),
        _QuickActionTile('Tout sél.', Icons.select_all_rounded, () => _sendCombo([0x11], 0x41)),
        _QuickActionTile('Alt+Tab', Icons.tab_rounded, () => _sendCombo([0x12], 0x09)),
        _QuickActionTile('Fermer', Icons.close_rounded, () => _sendCombo([0x12], 0x73)),
        _QuickActionTile('Bureau', Icons.desktop_windows_rounded, () => _sendCombo([0x5B], 0x44)),
        _QuickActionTile('Verrouiller', Icons.lock_rounded, () => _sendCombo([0x5B], 0x4C)),
        _QuickActionTile('Tâches', Icons.monitor_heart_rounded, () => _sendCombo([0x11, 0x10], 0x1B)),
        _QuickActionTile('Précédent', Icons.skip_previous_rounded, () => widget.client.sendKeyTap(0xB1)),
        _QuickActionTile('Play/Pause', Icons.play_arrow_rounded, () => widget.client.sendKeyTap(0xB3)),
        _QuickActionTile('Suivant', Icons.skip_next_rounded, () => widget.client.sendKeyTap(0xB0)),
        _QuickActionTile('Vol -', Icons.volume_down_rounded, () => widget.client.sendKeyTap(0xAE)),
        _QuickActionTile('Muet', Icons.volume_off_rounded, () => widget.client.sendKeyTap(0xAD)),
        _QuickActionTile('Vol +', Icons.volume_up_rounded, () => widget.client.sendKeyTap(0xAF)),
      ],
    );
  }

  Widget _buildControlsContainer({required double height}) {
    final surface = RootMoteTokens.surfaceOf(context);
    final border = RootMoteTokens.borderOf(context);
    return Container(
      height: _landscape ? null : height,
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
      decoration: BoxDecoration(
        color: surface,
        border: Border(
          top: _landscape ? BorderSide.none : BorderSide(color: border),
          left: _landscape ? BorderSide(color: border) : BorderSide.none,
        ),
      ),
      child: Column(
        children: [
          SegmentedButton<int>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: 0,
                icon: Icon(Icons.mouse_rounded, size: 15),
                label: Text('Souris', style: TextStyle(fontSize: 12)),
              ),
              ButtonSegment(
                value: 1,
                icon: Icon(Icons.keyboard_rounded, size: 15),
                label: Text('Clavier', style: TextStyle(fontSize: 12)),
              ),
              ButtonSegment(
                value: 2,
                icon: Icon(Icons.bolt_rounded, size: 15),
                label: Text('Actions', style: TextStyle(fontSize: 12)),
              ),
            ],
            selected: {_controlTab},
            onSelectionChanged: (s) => setState(() => _controlTab = s.first),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: switch (_controlTab) {
              0 => _buildMousePanel(),
              1 => _buildKeyboardPanel(),
              _ => _buildActionsPanel(),
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;

    if (isLandscape) {
      return Scaffold(
        body: SafeArea(
          child: Row(
            children: [
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(child: _buildScreenViewport()),
                    Positioned(
                      top: 10,
                      left: 12,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.6),
                          borderRadius: BorderRadius.circular(24),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(
                                Icons.arrow_back_rounded,
                                color: Colors.white,
                                size: 20,
                              ),
                              onPressed: () => Navigator.of(context).pop(),
                            ),
                            IconButton(
                              icon: Icon(
                                _directTouch
                                    ? Icons.touch_app_rounded
                                    : Icons.zoom_in_rounded,
                                color: _directTouch
                                    ? RootMoteTokens.signalOf(context)
                                    : Colors.white,
                                size: 20,
                              ),
                              onPressed: () =>
                                  setState(() => _directTouch = !_directTouch),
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
                              onPressed: _openQualitySheet,
                            ),
                            IconButton(
                              tooltip: _showSidePanel
                                  ? 'Masquer le panneau'
                                  : 'Afficher Clavier/Souris',
                              icon: Icon(
                                _showSidePanel
                                    ? Icons.dock_rounded
                                    : Icons.keyboard_rounded,
                                color: Colors.white,
                                size: 20,
                              ),
                              onPressed: () => setState(
                                () => _showSidePanel = !_showSidePanel,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (_showSidePanel)
                SizedBox(
                  width: 310,
                  child: _buildControlsContainer(height: 0),
                ),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Bureau Complet'),
        actions: [
          IconButton(
            tooltip: _directTouch ? 'Mode Zoom' : 'Mode Tactile',
            icon: Icon(
              _directTouch ? Icons.touch_app_rounded : Icons.zoom_in_rounded,
              color: _directTouch
                  ? RootMoteTokens.signalOf(context)
                  : RootMoteTokens.textSecondaryOf(context),
            ),
            onPressed: () => setState(() => _directTouch = !_directTouch),
          ),
          IconButton(
            tooltip: _streaming ? 'Pause flux' : 'Reprendre flux',
            icon: Icon(
              _streaming
                  ? Icons.pause_circle_outline_rounded
                  : Icons.play_circle_outline_rounded,
            ),
            onPressed: () {
              setState(() => _streaming = !_streaming);
              if (_streaming) _pumpFrames();
            },
          ),
          IconButton(
            tooltip: 'Mode Paysage',
            icon: const Icon(Icons.stay_current_landscape_rounded),
            onPressed: _toggleOrientation,
          ),
          IconButton(
            tooltip: 'Qualité & FPS',
            icon: const Icon(Icons.tune_rounded),
            onPressed: _openQualitySheet,
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(child: _buildScreenViewport()),
          _buildControlsContainer(height: 255),
        ],
      ),
    );
  }
}

class _ModChip extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;
  const _ModChip(this.label, this.active, this.onTap);

  @override
  Widget build(BuildContext context) {
    return FilterChip(
      label: Text(label, style: const TextStyle(fontSize: 12)),
      selected: active,
      onSelected: (_) => onTap(),
      visualDensity: VisualDensity.compact,
    );
  }
}

class _KeyActionChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _KeyActionChip(this.label, this.onTap);

  @override
  Widget build(BuildContext context) {
    return ActionChip(
      label: Text(label, style: const TextStyle(fontSize: 12)),
      onPressed: onTap,
      visualDensity: VisualDensity.compact,
    );
  }
}

class _QuickActionTile extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  const _QuickActionTile(this.label, this.icon, this.onTap);

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        decoration: BoxDecoration(
          color: RootMoteTokens.surfaceRaisedOf(context),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: RootMoteTokens.borderOf(context)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 15, color: RootMoteTokens.signalOf(context)),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
