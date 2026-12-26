import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/client.dart';
import '../core/protocol.dart';
import '../core/theme.dart';

class TouchpadScreen extends StatefulWidget {
  final RootMoteClient client;
  const TouchpadScreen({super.key, required this.client});

  @override
  State<TouchpadScreen> createState() => _TouchpadScreenState();
}

class _TouchpadScreenState extends State<TouchpadScreen> {
  double _sensitivity = 1.8;
  bool _dragLock = false;

  // Sub-pixel accumulators so slow finger movements stay silky-smooth
  double _accX = 0;
  double _accY = 0;
  double _scrollAccX = 0;
  double _scrollAccY = 0;

  // Raw pointer tracking for 0ms lag multi-touch
  final Map<int, Offset> _pointers = {};
  int _maxPointersInGesture = 0;
  double _totalTravel = 0;
  int _gestureStartMs = 0;

  void _onPointerDown(PointerDownEvent e) {
    if (_pointers.isEmpty) {
      _maxPointersInGesture = 0;
      _totalTravel = 0;
      _gestureStartMs = DateTime.now().millisecondsSinceEpoch;
      _accX = 0;
      _accY = 0;
      _scrollAccX = 0;
      _scrollAccY = 0;
    }
    _pointers[e.pointer] = e.localPosition;
    if (_pointers.length > _maxPointersInGesture) {
      _maxPointersInGesture = _pointers.length;
    }
  }

  void _onPointerMove(PointerMoveEvent e) {
    final prev = _pointers[e.pointer];
    _pointers[e.pointer] = e.localPosition;
    if (prev == null) return;

    final delta = e.localPosition - prev;
    _totalTravel += delta.distance;

    if (_pointers.length >= 2) {
      // 2-finger smooth scrolling (divide by pointer count to avoid doubling)
      _scrollAccX += delta.dx * 3.0;
      _scrollAccY += delta.dy * 3.0;
      final sx = _scrollAccX.truncate();
      final sy = _scrollAccY.truncate();
      if (sx != 0 || sy != 0) {
        _scrollAccX -= sx;
        _scrollAccY -= sy;
        widget.client.sendMouseScroll(sx, sy);
      }
    } else {
      // 1-finger 0ms precision cursor movement with sub-pixel accumulation
      _accX += delta.dx * _sensitivity;
      _accY += delta.dy * _sensitivity;
      final dx = _accX.truncate();
      final dy = _accY.truncate();
      if (dx != 0 || dy != 0) {
        _accX -= dx;
        _accY -= dy;
        widget.client.sendMouseMove(dx, dy);
      }
    }
  }

  void _onPointerUp(PointerUpEvent e) {
    _pointers.remove(e.pointer);
    if (_pointers.isEmpty) {
      final elapsed = DateTime.now().millisecondsSinceEpoch - _gestureStartMs;
      if (elapsed < 220 && _totalTravel < 14) {
        if (_maxPointersInGesture == 1) {
          widget.client.sendMouseButton(MouseBtn.left, true);
          widget.client.sendMouseButton(MouseBtn.left, false);
          HapticFeedback.lightImpact();
        } else if (_maxPointersInGesture >= 2) {
          widget.client.sendMouseButton(MouseBtn.right, true);
          widget.client.sendMouseButton(MouseBtn.right, false);
          HapticFeedback.mediumImpact();
        }
      }
    }
  }

  void _onPointerCancel(PointerCancelEvent e) {
    _pointers.remove(e.pointer);
  }

  @override
  Widget build(BuildContext context) {
    final connected = widget.client.isConnected;

    return Column(
      children: [
        if (!connected)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: RootMoteTokens.dangerDim,
              borderRadius: BorderRadius.circular(RootMoteTokens.radiusControl),
              border: Border.all(
                color: RootMoteTokens.danger.withValues(alpha: 0.4),
              ),
            ),
            child: const Text(
              'Non connecté — allez dans l’onglet Connexion pour relier votre PC.',
              style: TextStyle(fontSize: 12, color: Color(0xFFFCA5A5)),
            ),
          ),

        // Minimalist top bar: only drag lock + discreet settings button (maximizes trackpad space)
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
          child: Row(
            children: [
              FilterChip(
                label: const Text('Glisser', style: TextStyle(fontSize: 12)),
                selected: _dragLock,
                onSelected: (v) {
                  setState(() => _dragLock = v);
                  widget.client.sendMouseButton(MouseBtn.left, v);
                  HapticFeedback.selectionClick();
                },
              ),
              const Spacer(),
              Text(
                '${_sensitivity.toStringAsFixed(1)}×',
                style: RootMoteTokens.tabular.copyWith(
                  fontSize: 12,
                  color: RootMoteTokens.textSecondaryOf(context),
                ),
              ),
              IconButton(
                tooltip: 'Régler la sensibilité',
                icon: const Icon(Icons.tune_rounded, size: 20),
                onPressed: () {
                  showModalBottomSheet<void>(
                    context: context,
                    backgroundColor: RootMoteTokens.surfaceOf(context),
                    shape: const RoundedRectangleBorder(
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(20),
                      ),
                    ),
                    builder: (ctx) => StatefulBuilder(
                      builder: (ctx, setModal) => Padding(
                        padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Expanded(
                                  child: Text(
                                    'Sensibilité du touchpad',
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                Text(
                                  '${_sensitivity.toStringAsFixed(1)}×',
                                  style: RootMoteTokens.tabular.copyWith(
                                    color: RootMoteTokens.signalOf(context),
                                  ),
                                ),
                              ],
                            ),
                            Slider(
                              value: _sensitivity,
                              min: 0.5,
                              max: 4.0,
                              divisions: 14,
                              onChanged: (v) {
                                setModal(() => _sensitivity = v);
                                setState(() {});
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),

        // Raw 0ms Multi-touch trackpad surface
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: _onPointerDown,
              onPointerMove: _onPointerMove,
              onPointerUp: _onPointerUp,
              onPointerCancel: _onPointerCancel,
              child: Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  color: RootMoteTokens.surfaceOf(context),
                  borderRadius: BorderRadius.circular(
                    RootMoteTokens.radiusSurface,
                  ),
                  border: Border.all(
                    color: connected
                        ? RootMoteTokens.borderOf(context)
                        : RootMoteTokens.danger.withValues(alpha: 0.3),
                  ),
                ),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.touch_app_rounded,
                        size: 36,
                        color: RootMoteTokens.textMutedOf(context),
                      ),
                      SizedBox(height: 8),
                      Text(
                        '1 doigt : Curseur · Tap : Clic gauche\n2 doigts : Défilement · Tap 2 doigts : Clic droit',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: RootMoteTokens.textSecondaryOf(context),
                          fontSize: 13,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),

        // Dedicated hardware-style mouse buttons
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(
                flex: 3,
                child: _MouseButtonPad(
                  label: 'Clic Gauche',
                  onState: (down) =>
                      widget.client.sendMouseButton(MouseBtn.left, down),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: _MouseButtonPad(
                  label: 'Milieu',
                  onState: (down) =>
                      widget.client.sendMouseButton(MouseBtn.middle, down),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 3,
                child: _MouseButtonPad(
                  label: 'Clic Droit',
                  onState: (down) =>
                      widget.client.sendMouseButton(MouseBtn.right, down),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MouseButtonPad extends StatefulWidget {
  final String label;
  final ValueChanged<bool> onState;
  const _MouseButtonPad({required this.label, required this.onState});

  @override
  State<_MouseButtonPad> createState() => _MouseButtonPadState();
}

class _MouseButtonPadState extends State<_MouseButtonPad> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) {
        setState(() => _pressed = true);
        widget.onState(true);
        HapticFeedback.selectionClick();
      },
      onPointerUp: (_) {
        setState(() => _pressed = false);
        widget.onState(false);
      },
      onPointerCancel: (_) {
        if (_pressed) {
          setState(() => _pressed = false);
          widget.onState(false);
        }
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 50),
        height: 56,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: _pressed
              ? RootMoteTokens.signalOf(context)
              : RootMoteTokens.surfaceRaisedOf(context),
          borderRadius: BorderRadius.circular(RootMoteTokens.radiusControl),
          border: Border.all(
            color: _pressed ? RootMoteTokens.signalOf(context) : RootMoteTokens.borderOf(context),
          ),
        ),
        child: Text(
          widget.label,
          style: TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 13,
            color: _pressed
                ? const Color(0xFF061B14)
                : RootMoteTokens.textPrimaryOf(context),
          ),
        ),
      ),
    );
  }
}
