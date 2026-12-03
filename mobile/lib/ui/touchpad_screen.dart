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
  double _sensitivity = 1.6;
  bool _dragLock = false;
  int _activePointers = 0;
  Offset? _lastFocal;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // Top sensitivity control strip
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
          child: Row(
            children: [
              const Icon(Icons.speed_rounded, size: 18, color: RootMoteTokens.textSecondary),
              const SizedBox(width: 8),
              Text(
                '${_sensitivity.toStringAsFixed(1)}×',
                style: RootMoteTokens.tabular.copyWith(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: RootMoteTokens.textPrimary,
                ),
              ),
              Expanded(
                child: Slider(
                  value: _sensitivity,
                  min: 0.5,
                  max: 4.0,
                  divisions: 14,
                  onChanged: (v) => setState(() => _sensitivity = v),
                ),
              ),
              FilterChip(
                label: const Text('Glisser', style: TextStyle(fontSize: 12)),
                selected: _dragLock,
                onSelected: (v) {
                  setState(() => _dragLock = v);
                  widget.client.sendMouseButton(MouseBtn.left, v);
                  HapticFeedback.selectionClick();
                },
              ),
            ],
          ),
        ),

        // Multi-touch trackpad surface
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Listener(
              onPointerDown: (_) => _activePointers++,
              onPointerUp: (_) => _activePointers = (_activePointers - 1).clamp(0, 10),
              onPointerCancel: (_) => _activePointers = 0,
              child: GestureDetector(
                onTap: () {
                  widget.client.sendMouseButton(MouseBtn.left, true);
                  widget.client.sendMouseButton(MouseBtn.left, false);
                  HapticFeedback.lightImpact();
                },
                onDoubleTap: () {
                  for (int i = 0; i < 2; i++) {
                    widget.client.sendMouseButton(MouseBtn.left, true);
                    widget.client.sendMouseButton(MouseBtn.left, false);
                  }
                  HapticFeedback.lightImpact();
                },
                onScaleStart: (details) => _lastFocal = details.focalPoint,
                onScaleUpdate: (details) {
                  final prev = _lastFocal;
                  _lastFocal = details.focalPoint;
                  if (prev == null) return;
                  final delta = details.focalPoint - prev;

                  if (details.pointerCount >= 2 || _activePointers >= 2) {
                    final sy = (delta.dy * 6).round();
                    final sx = (delta.dx * 6).round();
                    if (sy != 0 || sx != 0) {
                      widget.client.sendMouseScroll(sx, sy);
                    }
                  } else {
                    final dx = (delta.dx * _sensitivity).round();
                    final dy = (delta.dy * _sensitivity).round();
                    widget.client.sendMouseMove(dx, dy);
                  }
                },
                onScaleEnd: (_) => _lastFocal = null,
                child: Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: RootMoteTokens.surface,
                    borderRadius: BorderRadius.circular(RootMoteTokens.radiusSurface),
                    border: Border.all(color: RootMoteTokens.border),
                  ),
                  child: const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.touch_app_rounded, size: 36, color: RootMoteTokens.textMuted),
                        SizedBox(height: 8),
                        Text(
                          '1 doigt : Curseur · Tap : Clic gauche\n2 doigts : Défilement fluide',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: RootMoteTokens.textSecondary,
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
                  onState: (down) => widget.client.sendMouseButton(MouseBtn.left, down),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: _MouseButtonPad(
                  label: 'Milieu',
                  onState: (down) => widget.client.sendMouseButton(MouseBtn.middle, down),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 3,
                child: _MouseButtonPad(
                  label: 'Clic Droit',
                  onState: (down) => widget.client.sendMouseButton(MouseBtn.right, down),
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
    return GestureDetector(
      onTapDown: (_) {
        setState(() => _pressed = true);
        widget.onState(true);
        HapticFeedback.selectionClick();
      },
      onTapUp: (_) {
        setState(() => _pressed = false);
        widget.onState(false);
      },
      onTapCancel: () {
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
          color: _pressed ? RootMoteTokens.signal : RootMoteTokens.surfaceRaised,
          borderRadius: BorderRadius.circular(RootMoteTokens.radiusControl),
          border: Border.all(
            color: _pressed ? RootMoteTokens.signal : RootMoteTokens.border,
          ),
        ),
        child: Text(
          widget.label,
          style: TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 13,
            color: _pressed ? const Color(0xFF061B14) : RootMoteTokens.textPrimary,
          ),
        ),
      ),
    );
  }
}
