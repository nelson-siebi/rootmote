import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sensors_plus/sensors_plus.dart';
import '../core/client.dart';
import '../core/protocol.dart';

class GamepadScreen extends StatefulWidget {
  final RootMoteClient client;
  const GamepadScreen({super.key, required this.client});

  @override
  State<GamepadScreen> createState() => _GamepadScreenState();
}

class _GamepadScreenState extends State<GamepadScreen> {
  final GamepadState _state = GamepadState();
  bool _gyroEnabled = false;
  bool _landscape = false;
  GyroMode _gyroMode = GyroMode.rightStick;
  StreamSubscription<GyroscopeEvent>? _gyroSub;

  @override
  void dispose() {
    _gyroSub?.cancel();
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    super.dispose();
  }

  void _toggleOrientation() {
    setState(() => _landscape = !_landscape);
    if (_landscape) {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
      ]);
    }
  }

  void _emitState() {
    widget.client.sendGamepad(_state);
  }

  void _setButton(int mask, bool pressed) {
    if (pressed) {
      _state.buttons |= mask;
      if (widget.client.hapticsEnabled) {
        HapticFeedback.lightImpact();
      }
    } else {
      _state.buttons &= ~mask;
    }
    _emitState();
  }

  void _toggleGyro(bool enabled) {
    setState(() => _gyroEnabled = enabled);
    _gyroSub?.cancel();
    _gyroSub = null;
    if (enabled) {
      _gyroSub = gyroscopeEventStream(
        samplingPeriod: const Duration(milliseconds: 12), // ~83 Hz smooth aiming
      ).listen((ev) {
        final gx = (ev.x * 100).round();
        final gy = (ev.y * 100).round();
        final gz = (ev.z * 100).round();
        if (gx.abs() > 2 || gy.abs() > 2 || gz.abs() > 2) {
          widget.client.sendGyro(gx, gy, gz, _gyroMode);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Column(
        children: [
          if (widget.client.isConnected && !widget.client.hasGamepad)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFF2B2110),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFF59E0B).withValues(alpha: 0.45)),
              ),
              child: const Text(
                'Manette Xbox 360 inactive sur ce PC : installez ViGEmBus (Windows) ou scripts/install-linux.sh (Linux). Le mode Gyro → Souris reste actif.',
                style: TextStyle(fontSize: 11, color: Color(0xFFFDE68A)),
              ),
            ),

          // Top Triggers + Gyro / Haptics / Landscape Controls
          Row(
            children: [
              _TriggerBtn(
                label: 'LT',
                onChanged: (down) {
                  _state.lt = down ? 255 : 0;
                  _emitState();
                },
              ),
              const SizedBox(width: 6),
              _TriggerBtn(
                label: 'LB',
                onChanged: (down) => _setButton(GamepadBtn.lb, down),
              ),
              const Spacer(),
              IconButton(
                tooltip: _landscape ? 'Mode Portrait' : 'Mode Paysage',
                icon: Icon(
                  _landscape ? Icons.stay_current_portrait_rounded : Icons.stay_current_landscape_rounded,
                  size: 20,
                ),
                onPressed: _toggleOrientation,
              ),
              FilterChip(
                avatar: const Icon(Icons.screen_rotation_alt_rounded, size: 16),
                label: Text(_gyroEnabled ? 'Gyro ON' : 'Gyro', style: const TextStyle(fontSize: 11)),
                selected: _gyroEnabled,
                onSelected: _toggleGyro,
              ),
              const SizedBox(width: 6),
              if (_gyroEnabled)
                ActionChip(
                  label: Text(
                    _gyroMode == GyroMode.rightStick ? 'Stick D' : 'Souris',
                    style: const TextStyle(fontSize: 11),
                  ),
                  onPressed: () {
                    setState(() {
                      _gyroMode = _gyroMode == GyroMode.rightStick
                          ? GyroMode.mouse
                          : GyroMode.rightStick;
                    });
                  },
                ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: 'Retour haptique (vibrations)',
                icon: Icon(
                  widget.client.hapticsEnabled ? Icons.vibration_rounded : Icons.mobile_off_rounded,
                  color: widget.client.hapticsEnabled ? cs.primary : Colors.white38,
                ),
                onPressed: () {
                  setState(() {
                    widget.client.hapticsEnabled = !widget.client.hapticsEnabled;
                  });
                },
              ),
              const Spacer(),
              _TriggerBtn(
                label: 'RB',
                onChanged: (down) => _setButton(GamepadBtn.rb, down),
              ),
              const SizedBox(width: 6),
              _TriggerBtn(
                label: 'RT',
                onChanged: (down) {
                  _state.rt = down ? 255 : 0;
                  _emitState();
                },
              ),
            ],
          ),

          const SizedBox(height: 10),

          // Main Gamepad Controls (Multi-touch Sticks + D-Pad + ABXY)
          Expanded(
            child: Row(
              children: [
                // Left side: Left Stick + D-Pad
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _VirtualStick(
                        label: 'L',
                        onMove: (x, y) {
                          _state.lx = (x * 32767).round();
                          _state.ly = (-y * 32767).round();
                          _emitState();
                        },
                      ),
                      _DPad(
                        onButton: _setButton,
                      ),
                    ],
                  ),
                ),

                // Center: Back / Guide / Start
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _SmallOvalBtn('BACK', (d) => _setButton(GamepadBtn.back, d)),
                    const SizedBox(height: 14),
                    _SmallOvalBtn('HOME', (d) => _setButton(GamepadBtn.guide, d)),
                    const SizedBox(height: 14),
                    _SmallOvalBtn('START', (d) => _setButton(GamepadBtn.start, d)),
                  ],
                ),

                // Right side: ABXY + Right Stick
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _AbxyCluster(onButton: _setButton),
                      _VirtualStick(
                        label: 'R',
                        onMove: (x, y) {
                          _state.rx = (x * 32767).round();
                          _state.ry = (-y * 32767).round();
                          _emitState();
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _VirtualStick extends StatefulWidget {
  final String label;
  final void Function(double x, double y) onMove;
  const _VirtualStick({required this.label, required this.onMove});

  @override
  State<_VirtualStick> createState() => _VirtualStickState();
}

class _VirtualStickState extends State<_VirtualStick> {
  static const double _size = 136;
  static const double _radius = _size / 2;
  static const double _knobRadius = 28;

  Offset _knob = Offset.zero;

  void _updateFromLocal(Offset local) {
    final center = const Offset(_radius, _radius);
    var delta = local - center;
    final maxDist = _radius - _knobRadius;
    final dist = delta.distance;
    if (dist > maxDist && dist > 0) {
      delta = Offset(delta.dx / dist * maxDist, delta.dy / dist * maxDist);
    }
    setState(() => _knob = delta);
    final nx = (delta.dx / maxDist).clamp(-1.0, 1.0);
    final ny = (delta.dy / maxDist).clamp(-1.0, 1.0);
    widget.onMove(nx, ny);
  }

  void _reset() {
    setState(() => _knob = Offset.zero);
    widget.onMove(0, 0);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Listener(
      onPointerDown: (e) => _updateFromLocal(e.localPosition),
      onPointerMove: (e) => _updateFromLocal(e.localPosition),
      onPointerUp: (_) => _reset(),
      onPointerCancel: (_) => _reset(),
      child: Container(
        width: _size,
        height: _size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: cs.surfaceContainerHighest,
          border: Border.all(color: cs.primary.withValues(alpha: 0.4), width: 2),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Transform.translate(
              offset: _knob,
              child: Container(
                width: _knobRadius * 2,
                height: _knobRadius * 2,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: cs.primary,
                  border: Border.all(color: Colors.white24, width: 1.5),
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.black54,
                      offset: Offset(0, 4),
                      blurRadius: 8,
                    ),
                  ],
                ),
                child: Text(
                  widget.label,
                  style: TextStyle(fontWeight: FontWeight.bold, color: cs.onPrimary),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AbxyCluster extends StatelessWidget {
  final void Function(int mask, bool pressed) onButton;
  const _AbxyCluster({required this.onButton});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 144,
      height: 144,
      child: Stack(
        children: [
          Align(
            alignment: Alignment.topCenter,
            child: _FaceBtn('Y', Colors.amber, (d) => onButton(GamepadBtn.y, d)),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: _FaceBtn('A', Colors.green, (d) => onButton(GamepadBtn.a, d)),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: _FaceBtn('X', Colors.blue, (d) => onButton(GamepadBtn.x, d)),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: _FaceBtn('B', Colors.redAccent, (d) => onButton(GamepadBtn.b, d)),
          ),
        ],
      ),
    );
  }
}

class _DPad extends StatelessWidget {
  final void Function(int mask, bool pressed) onButton;
  const _DPad({required this.onButton});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 126,
      height: 126,
      child: Stack(
        children: [
          Align(
            alignment: Alignment.topCenter,
            child: _DirBtn(Icons.arrow_drop_up_rounded, (d) => onButton(GamepadBtn.dpadUp, d)),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: _DirBtn(Icons.arrow_drop_down_rounded, (d) => onButton(GamepadBtn.dpadDown, d)),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: _DirBtn(Icons.arrow_left_rounded, (d) => onButton(GamepadBtn.dpadLeft, d)),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: _DirBtn(Icons.arrow_right_rounded, (d) => onButton(GamepadBtn.dpadRight, d)),
          ),
        ],
      ),
    );
  }
}

class _FaceBtn extends StatefulWidget {
  final String label;
  final Color accent;
  final ValueChanged<bool> onChanged;
  const _FaceBtn(this.label, this.accent, this.onChanged);

  @override
  State<_FaceBtn> createState() => _FaceBtnState();
}

class _FaceBtnState extends State<_FaceBtn> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) {
        setState(() => _down = true);
        widget.onChanged(true);
      },
      onPointerUp: (_) {
        setState(() => _down = false);
        widget.onChanged(false);
      },
      onPointerCancel: (_) {
        if (_down) {
          setState(() => _down = false);
          widget.onChanged(false);
        }
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 40),
        width: 48,
        height: 48,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: _down ? widget.accent : widget.accent.withValues(alpha: 0.25),
          border: Border.all(color: widget.accent, width: 2),
        ),
        child: Text(
          widget.label,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Colors.white),
        ),
      ),
    );
  }
}

class _DirBtn extends StatefulWidget {
  final IconData icon;
  final ValueChanged<bool> onChanged;
  const _DirBtn(this.icon, this.onChanged);

  @override
  State<_DirBtn> createState() => _DirBtnState();
}

class _DirBtnState extends State<_DirBtn> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Listener(
      onPointerDown: (_) {
        setState(() => _down = true);
        widget.onChanged(true);
      },
      onPointerUp: (_) {
        setState(() => _down = false);
        widget.onChanged(false);
      },
      onPointerCancel: (_) {
        if (_down) {
          setState(() => _down = false);
          widget.onChanged(false);
        }
      },
      child: Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          color: _down ? cs.primary : cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(widget.icon, size: 28),
      ),
    );
  }
}

class _TriggerBtn extends StatefulWidget {
  final String label;
  final ValueChanged<bool> onChanged;
  const _TriggerBtn({required this.label, required this.onChanged});

  @override
  State<_TriggerBtn> createState() => _TriggerBtnState();
}

class _TriggerBtnState extends State<_TriggerBtn> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Listener(
      onPointerDown: (_) {
        setState(() => _down = true);
        widget.onChanged(true);
      },
      onPointerUp: (_) {
        setState(() => _down = false);
        widget.onChanged(false);
      },
      onPointerCancel: (_) {
        if (_down) {
          setState(() => _down = false);
          widget.onChanged(false);
        }
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: _down ? cs.primary : cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          widget.label,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 12,
            color: _down ? cs.onPrimary : cs.onSurface,
          ),
        ),
      ),
    );
  }
}

class _SmallOvalBtn extends StatefulWidget {
  final String label;
  final ValueChanged<bool> onChanged;
  const _SmallOvalBtn(this.label, this.onChanged);

  @override
  State<_SmallOvalBtn> createState() => _SmallOvalBtnState();
}

class _SmallOvalBtnState extends State<_SmallOvalBtn> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Listener(
      onPointerDown: (_) {
        setState(() => _down = true);
        widget.onChanged(true);
      },
      onPointerUp: (_) {
        setState(() => _down = false);
        widget.onChanged(false);
      },
      onPointerCancel: (_) {
        if (_down) {
          setState(() => _down = false);
          widget.onChanged(false);
        }
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: _down ? cs.primary : cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          widget.label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.bold,
            color: _down ? cs.onPrimary : Colors.white70,
          ),
        ),
      ),
    );
  }
}

// Keep dart:math imported cleanly for future deadzone curves
double applyRadialDeadzone(double v, double deadzone) {
  final mag = v.abs();
  if (mag < deadzone) return 0;
  return math.min(1.0, (mag - deadzone) / (1.0 - deadzone)) * v.sign;
}
