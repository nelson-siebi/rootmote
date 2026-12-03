import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sensors_plus/sensors_plus.dart';
import '../core/client.dart';
import '../core/protocol.dart';
import '../core/theme.dart';

enum GamepadPreset { xbox, playstation, racing }

class GamepadScreen extends StatefulWidget {
  final RootMoteClient client;
  const GamepadScreen({super.key, required this.client});

  @override
  State<GamepadScreen> createState() => _GamepadScreenState();
}

class _GamepadScreenState extends State<GamepadScreen> {
  final GamepadState _state = GamepadState();
  GamepadPreset _preset = GamepadPreset.xbox;
  bool _gyroEnabled = false;
  bool _landscape = false;
  GyroMode _gyroMode = GyroMode.rightStick;

  // Configurable controller settings
  double _stickSensitivity = 1.0;
  double _deadzone = 0.08;
  double _controlScale = 1.0;
  double _wheelAngle = 0.0; // Visual steering wheel angle in racing mode

  StreamSubscription<GyroscopeEvent>? _gyroSub;
  StreamSubscription<AccelerometerEvent>? _accelSub;

  @override
  void dispose() {
    _gyroSub?.cancel();
    _accelSub?.cancel();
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
      SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    }
  }

  void _selectPreset(GamepadPreset next) {
    setState(() => _preset = next);
    _accelSub?.cancel();
    _accelSub = null;
    if (next == GamepadPreset.racing) {
      // Tilt steering via accelerometer for ultra-smooth Racing Wheel!
      _accelSub = accelerometerEventStream(
        samplingPeriod: const Duration(milliseconds: 16),
      ).listen((ev) {
        // Tilt angle mapped to -1.0..1.0
        final raw = (_landscape ? ev.y : -ev.x) / 6.5;
        final clamped = raw.clamp(-1.0, 1.0);
        final steered = applyRadialDeadzone(clamped, _deadzone);
        _state.lx = (steered * 32767).round();
        _emitState();
        if (mounted) setState(() => _wheelAngle = steered * 1.1);
      });
    } else {
      _wheelAngle = 0;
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
        samplingPeriod: const Duration(milliseconds: 12),
      ).listen((ev) {
        final gx = (ev.x * 100 * _stickSensitivity).round();
        final gy = (ev.y * 100 * _stickSensitivity).round();
        final gz = (ev.z * 100 * _stickSensitivity).round();
        if (gx.abs() > 2 || gy.abs() > 2 || gz.abs() > 2) {
          widget.client.sendGyro(gx, gy, gz, _gyroMode);
        }
      });
    }
  }

  Color _playerColor(int slot) {
    switch (slot) {
      case 1:
        return RootMoteTokens.signal;
      case 2:
        return const Color(0xFF38BDF8);
      case 3:
        return RootMoteTokens.amber;
      default:
        return const Color(0xFFF472B6);
    }
  }

  void _openConfigSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: RootMoteTokens.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Configuration de la manette',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      const Expanded(child: Text('Sensibilité sticks / gyro')),
                      Text(
                        '${_stickSensitivity.toStringAsFixed(1)}×',
                        style: RootMoteTokens.tabular.copyWith(color: RootMoteTokens.signal),
                      ),
                    ],
                  ),
                  Slider(
                    value: _stickSensitivity,
                    min: 0.5,
                    max: 2.0,
                    divisions: 15,
                    onChanged: (v) {
                      setModalState(() => _stickSensitivity = v);
                      setState(() {});
                    },
                  ),
                  Row(
                    children: [
                      const Expanded(child: Text('Zone morte (Deadzone)')),
                      Text(
                        '${(_deadzone * 100).round()}%',
                        style: RootMoteTokens.tabular.copyWith(color: RootMoteTokens.signal),
                      ),
                    ],
                  ),
                  Slider(
                    value: _deadzone,
                    min: 0.0,
                    max: 0.25,
                    divisions: 10,
                    onChanged: (v) {
                      setModalState(() => _deadzone = v);
                      setState(() {});
                    },
                  ),
                  Row(
                    children: [
                      const Expanded(child: Text('Taille des contrôles')),
                      Text(
                        '${(_controlScale * 100).round()}%',
                        style: RootMoteTokens.tabular.copyWith(color: RootMoteTokens.signal),
                      ),
                    ],
                  ),
                  Slider(
                    value: _controlScale,
                    min: 0.8,
                    max: 1.2,
                    divisions: 8,
                    onChanged: (v) {
                      setModalState(() => _controlScale = v);
                      setState(() {});
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Retour haptique (vibrations)'),
                    value: widget.client.hapticsEnabled,
                    onChanged: (v) {
                      setModalState(() => widget.client.hapticsEnabled = v);
                      setState(() {});
                    },
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final slot = widget.client.playerSlot;
    final pColor = _playerColor(slot);
    final isPs = _preset == GamepadPreset.playstation;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Column(
        children: [
          if (widget.client.isConnected && !widget.client.hasGamepad)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFF2B2110),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: RootMoteTokens.amber.withValues(alpha: 0.45)),
              ),
              child: const Text(
                'Installez ViGEmBus sur Windows (winget install Nefarius.ViGEmBus) pour la détection Xbox 360 dans vos jeux.',
                style: TextStyle(fontSize: 11, color: Color(0xFFFDE68A)),
              ),
            ),

          // Top Preset Switcher + Player Badge (J1-J4) + Settings + Orientation
          Row(
            children: [
              // Player Slot Badge (Multi-player J1..J4)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: pColor.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: pColor),
                ),
                child: Text(
                  'J$slot',
                  style: RootMoteTokens.tabular.copyWith(
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                    color: pColor,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SegmentedButton<GamepadPreset>(
                  showSelectedIcon: false,
                  style: const ButtonStyle(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  segments: const [
                    ButtonSegment(value: GamepadPreset.xbox, label: Text('Xbox', style: TextStyle(fontSize: 11))),
                    ButtonSegment(value: GamepadPreset.playstation, label: Text('PS', style: TextStyle(fontSize: 11))),
                    ButtonSegment(value: GamepadPreset.racing, label: Text('Volant', style: TextStyle(fontSize: 11))),
                  ],
                  selected: {_preset},
                  onSelectionChanged: (s) => _selectPreset(s.first),
                ),
              ),
              IconButton(
                tooltip: _landscape ? 'Portrait' : 'Paysage',
                icon: Icon(
                  _landscape ? Icons.stay_current_portrait_rounded : Icons.stay_current_landscape_rounded,
                  size: 20,
                ),
                onPressed: _toggleOrientation,
              ),
              IconButton(
                tooltip: 'Configurer la manette',
                icon: const Icon(Icons.tune_rounded, size: 20),
                onPressed: _openConfigSheet,
              ),
            ],
          ),

          const SizedBox(height: 6),

          // Triggers & Gyro Strip
          Row(
            children: [
              _TriggerBtn(
                label: isPs ? 'L2' : 'LT',
                onChanged: (down) {
                  _state.lt = down ? 255 : 0;
                  _emitState();
                },
              ),
              const SizedBox(width: 6),
              _TriggerBtn(
                label: isPs ? 'L1' : 'LB',
                onChanged: (down) => _setButton(GamepadBtn.lb, down),
              ),
              const Spacer(),
              FilterChip(
                avatar: const Icon(Icons.screen_rotation_alt_rounded, size: 15),
                label: Text(_gyroEnabled ? 'Gyro ON' : 'Gyro', style: const TextStyle(fontSize: 11)),
                selected: _gyroEnabled,
                onSelected: _toggleGyro,
              ),
              if (_gyroEnabled) ...[
                const SizedBox(width: 6),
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
              ],
              const Spacer(),
              _TriggerBtn(
                label: isPs ? 'R1' : 'RB',
                onChanged: (down) => _setButton(GamepadBtn.rb, down),
              ),
              const SizedBox(width: 6),
              _TriggerBtn(
                label: isPs ? 'R2' : 'RT',
                onChanged: (down) {
                  _state.rt = down ? 255 : 0;
                  _emitState();
                },
              ),
            ],
          ),

          const SizedBox(height: 8),

          // Main Controller Layout
          Expanded(
            child: _preset == GamepadPreset.racing
                ? _buildRacingLayout()
                : _buildStandardLayout(isPs: isPs),
          ),
        ],
      ),
    );
  }

  Widget _buildStandardLayout({required bool isPs}) {
    final stickSize = 132.0 * _controlScale;
    final clusterSize = 140.0 * _controlScale;

    return Row(
      children: [
        // Left: Stick + D-Pad
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _VirtualStick(
                label: isPs ? 'L3' : 'L',
                size: stickSize,
                onMove: (x, y) {
                  final sx = applyRadialDeadzone(x * _stickSensitivity, _deadzone);
                  final sy = applyRadialDeadzone(y * _stickSensitivity, _deadzone);
                  _state.lx = (sx * 32767).round();
                  _state.ly = (-sy * 32767).round();
                  _emitState();
                },
              ),
              _DPad(onButton: _setButton),
            ],
          ),
        ),

        // Center: Back / Guide / Start
        Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _SmallOvalBtn(isPs ? 'SHARE' : 'BACK', (d) => _setButton(GamepadBtn.back, d)),
            const SizedBox(height: 14),
            _SmallOvalBtn(isPs ? 'PS' : 'HOME', (d) => _setButton(GamepadBtn.guide, d)),
            const SizedBox(height: 14),
            _SmallOvalBtn(isPs ? 'OPT' : 'START', (d) => _setButton(GamepadBtn.start, d)),
          ],
        ),

        // Right: Face Buttons + Right Stick
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _FaceCluster(isPs: isPs, size: clusterSize, onButton: _setButton),
              _VirtualStick(
                label: isPs ? 'R3' : 'R',
                size: stickSize,
                onMove: (x, y) {
                  final sx = applyRadialDeadzone(x * _stickSensitivity, _deadzone);
                  final sy = applyRadialDeadzone(y * _stickSensitivity, _deadzone);
                  _state.rx = (sx * 32767).round();
                  _state.ry = (-sy * 32767).round();
                  _emitState();
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildRacingLayout() {
    return Row(
      children: [
        // Left Pedal: Brake (LT) + Handbrake (B)
        Expanded(
          child: Column(
            children: [
              Expanded(
                flex: 3,
                child: _PedalBtn(
                  label: 'FREIN',
                  accent: RootMoteTokens.danger,
                  onChanged: (down) {
                    _state.lt = down ? 255 : 0;
                    _emitState();
                  },
                ),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: _PedalBtn(
                  label: 'FREIN À MAIN',
                  accent: RootMoteTokens.amber,
                  onChanged: (down) => _setButton(GamepadBtn.b, down),
                ),
              ),
            ],
          ),
        ),

        // Center Visual Steering Wheel (driven by phone tilt!)
        Expanded(
          flex: 2,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Transform.rotate(
                angle: _wheelAngle,
                child: Container(
                  width: 148,
                  height: 148,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: RootMoteTokens.surface,
                    border: Border.all(color: RootMoteTokens.signal, width: 6),
                  ),
                  child: const Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.directions_car_rounded, size: 36, color: RootMoteTokens.signal),
                      SizedBox(height: 4),
                      Text(
                        'Inclinez pour\ntourner',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 11, color: RootMoteTokens.textSecondary),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _SmallOvalBtn('VITESSE -', (d) => _setButton(GamepadBtn.lb, d)),
                  const SizedBox(width: 10),
                  _SmallOvalBtn('VITESSE +', (d) => _setButton(GamepadBtn.rb, d)),
                ],
              ),
            ],
          ),
        ),

        // Right Pedal: Gas (RT) + Nitro (A)
        Expanded(
          child: Column(
            children: [
              Expanded(
                flex: 3,
                child: _PedalBtn(
                  label: 'ACCÉLÉRER',
                  accent: RootMoteTokens.signal,
                  onChanged: (down) {
                    _state.rt = down ? 255 : 0;
                    _emitState();
                  },
                ),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: _PedalBtn(
                  label: 'NITRO',
                  accent: const Color(0xFF38BDF8),
                  onChanged: (down) => _setButton(GamepadBtn.a, down),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PedalBtn extends StatefulWidget {
  final String label;
  final Color accent;
  final ValueChanged<bool> onChanged;
  const _PedalBtn({required this.label, required this.accent, required this.onChanged});

  @override
  State<_PedalBtn> createState() => _PedalBtnState();
}

class _PedalBtnState extends State<_PedalBtn> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) {
        setState(() => _down = true);
        widget.onChanged(true);
        HapticFeedback.mediumImpact();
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
        duration: const Duration(milliseconds: 50),
        width: double.infinity,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: _down ? widget.accent : widget.accent.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: widget.accent, width: 2),
        ),
        child: Text(
          widget.label,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 13,
            color: _down ? const Color(0xFF061B14) : Colors.white,
          ),
        ),
      ),
    );
  }
}

class _VirtualStick extends StatefulWidget {
  final String label;
  final double size;
  final void Function(double x, double y) onMove;
  const _VirtualStick({required this.label, required this.size, required this.onMove});

  @override
  State<_VirtualStick> createState() => _VirtualStickState();
}

class _VirtualStickState extends State<_VirtualStick> {
  Offset _knob = Offset.zero;

  void _updateFromLocal(Offset local) {
    final radius = widget.size / 2;
    final knobRadius = widget.size * 0.21;
    final center = Offset(radius, radius);
    var delta = local - center;
    final maxDist = radius - knobRadius;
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
    final knobSize = widget.size * 0.42;

    return Listener(
      onPointerDown: (e) => _updateFromLocal(e.localPosition),
      onPointerMove: (e) => _updateFromLocal(e.localPosition),
      onPointerUp: (_) => _reset(),
      onPointerCancel: (_) => _reset(),
      child: Container(
        width: widget.size,
        height: widget.size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: RootMoteTokens.surface,
          border: Border.all(color: RootMoteTokens.border, width: 2),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Transform.translate(
              offset: _knob,
              child: Container(
                width: knobSize,
                height: knobSize,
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

class _FaceCluster extends StatelessWidget {
  final bool isPs;
  final double size;
  final void Function(int mask, bool pressed) onButton;
  const _FaceCluster({required this.isPs, required this.size, required this.onButton});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        children: [
          Align(
            alignment: Alignment.topCenter,
            child: _FaceBtn(
              isPs ? '△' : 'Y',
              isPs ? const Color(0xFF10B981) : Colors.amber,
              (d) => onButton(GamepadBtn.y, d),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: _FaceBtn(
              isPs ? '✕' : 'A',
              isPs ? const Color(0xFF60A5FA) : Colors.green,
              (d) => onButton(GamepadBtn.a, d),
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: _FaceBtn(
              isPs ? '□' : 'X',
              isPs ? const Color(0xFFF472B6) : Colors.blue,
              (d) => onButton(GamepadBtn.x, d),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: _FaceBtn(
              isPs ? '○' : 'B',
              Colors.redAccent,
              (d) => onButton(GamepadBtn.b, d),
            ),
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
      width: 120,
      height: 120,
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
        width: 46,
        height: 46,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: _down ? widget.accent : widget.accent.withValues(alpha: 0.22),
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
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: _down ? RootMoteTokens.signal : RootMoteTokens.surfaceRaised,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: RootMoteTokens.border),
        ),
        child: Icon(widget.icon, size: 26),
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
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          color: _down ? RootMoteTokens.signal : RootMoteTokens.surfaceRaised,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: RootMoteTokens.border),
        ),
        child: Text(
          widget.label,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 12,
            color: _down ? const Color(0xFF061B14) : RootMoteTokens.textPrimary,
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
          color: _down ? RootMoteTokens.signal : RootMoteTokens.surfaceRaised,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: RootMoteTokens.border),
        ),
        child: Text(
          widget.label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.bold,
            color: _down ? const Color(0xFF061B14) : RootMoteTokens.textSecondary,
          ),
        ),
      ),
    );
  }
}

double applyRadialDeadzone(double v, double deadzone) {
  final mag = v.abs();
  if (mag < deadzone) return 0;
  return math.min(1.0, (mag - deadzone) / (1.0 - deadzone)) * v.sign;
}
