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

  double _stickSensitivity = 1.0;
  double _deadzone = 0.08;
  double _controlScale = 1.0;
  double _wheelAngle = 0.0;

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
      _accelSub = accelerometerEventStream(
        samplingPeriod: const Duration(milliseconds: 16),
      ).listen((ev) {
        final raw = (_landscape ? ev.y : -ev.x) / 6.5;
        final clamped = raw.clamp(-1.0, 1.0);
        final steered = applyRadialDeadzone(clamped, _deadzone);
        _state.lx = (steered * 32767).round();
        _emitState();
        if (mounted) setState(() => _wheelAngle = steered * 1.25);
      });
    } else {
      _wheelAngle = 0;
    }
  }

  void _emitState() => widget.client.sendGamepad(_state);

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
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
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
                'Pour les jeux PC Windows, installez ViGEmBus (winget install Nefarius.ViGEmBus).',
                style: TextStyle(fontSize: 11, color: Color(0xFFFDE68A)),
              ),
            ),

          // Top Toolbar: Player Slot + Preset Selector + Orientation + Config
          Row(
            children: [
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
                    ButtonSegment(value: GamepadPreset.playstation, label: Text('DualSense', style: TextStyle(fontSize: 11))),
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

          // Sculpted Hardware Controller Chassis
          Expanded(
            child: Container(
              padding: const EdgeInsets.fromLTRB(10, 10, 10, 12),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: isPs
                      ? const [Color(0xFF1A1F2B), Color(0xFF11151E)]
                      : const [Color(0xFF171B22), Color(0xFF0E1117)],
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                ),
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: const Color(0xFF2D3648), width: 1.5),
                boxShadow: const [
                  BoxShadow(
                    color: Colors.black54,
                    offset: Offset(0, 6),
                    blurRadius: 16,
                  ),
                ],
              ),
              child: Column(
                children: [
                  // Curved Shoulder Triggers & Bumpers + Gyro Strip
                  Row(
                    children: [
                      _ShoulderTrigger(
                        label: isPs ? 'L2' : 'LT',
                        isLeft: true,
                        onChanged: (down) {
                          _state.lt = down ? 255 : 0;
                          _emitState();
                        },
                      ),
                      const SizedBox(width: 6),
                      _ShoulderBumper(
                        label: isPs ? 'L1' : 'LB',
                        onChanged: (down) => _setButton(GamepadBtn.lb, down),
                      ),
                      const Spacer(),
                      FilterChip(
                        visualDensity: VisualDensity.compact,
                        avatar: const Icon(Icons.screen_rotation_alt_rounded, size: 14),
                        label: Text(_gyroEnabled ? 'Gyro ON' : 'Gyro', style: const TextStyle(fontSize: 11)),
                        selected: _gyroEnabled,
                        onSelected: _toggleGyro,
                      ),
                      if (_gyroEnabled) ...[
                        const SizedBox(width: 4),
                        ActionChip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            _gyroMode == GyroMode.rightStick ? 'Stick D' : 'Souris',
                            style: const TextStyle(fontSize: 10),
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
                      _ShoulderBumper(
                        label: isPs ? 'R1' : 'RB',
                        onChanged: (down) => _setButton(GamepadBtn.rb, down),
                      ),
                      const SizedBox(width: 6),
                      _ShoulderTrigger(
                        label: isPs ? 'R2' : 'RT',
                        isLeft: false,
                        onChanged: (down) {
                          _state.rt = down ? 255 : 0;
                          _emitState();
                        },
                      ),
                    ],
                  ),

                  const SizedBox(height: 8),

                  // Controller Surface
                  Expanded(
                    child: _preset == GamepadPreset.racing
                        ? _buildRacingLayout()
                        : _buildStandardLayout(isPs: isPs, pColor: pColor),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStandardLayout({required bool isPs, required Color pColor}) {
    final stickSize = 128.0 * _controlScale;
    final clusterSize = 138.0 * _controlScale;

    return Row(
      children: [
        // Left Side: Stick & Unified Cross D-Pad
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: isPs
                ? [
                    _UnifiedCrossDPad(onButton: _setButton),
                    _RealisticThumbstick(
                      label: 'L3',
                      size: stickSize,
                      accent: pColor,
                      onMove: (x, y) {
                        final sx = applyRadialDeadzone(x * _stickSensitivity, _deadzone);
                        final sy = applyRadialDeadzone(y * _stickSensitivity, _deadzone);
                        _state.lx = (sx * 32767).round();
                        _state.ly = (-sy * 32767).round();
                        _emitState();
                      },
                    ),
                  ]
                : [
                    _RealisticThumbstick(
                      label: 'L',
                      size: stickSize,
                      accent: pColor,
                      onMove: (x, y) {
                        final sx = applyRadialDeadzone(x * _stickSensitivity, _deadzone);
                        final sy = applyRadialDeadzone(y * _stickSensitivity, _deadzone);
                        _state.lx = (sx * 32767).round();
                        _state.ly = (-sy * 32767).round();
                        _emitState();
                      },
                    ),
                    _UnifiedCrossDPad(onButton: _setButton),
                  ],
          ),
        ),

        // Center Console: View/Share + Illuminated Guide/PS + Menu/Options
        Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _CenterPillBtn(isPs ? 'SHARE' : 'VIEW', (d) => _setButton(GamepadBtn.back, d)),
            const SizedBox(height: 16),
            _GuideHomeBtn(
              label: isPs ? 'PS' : 'X',
              accent: pColor,
              onChanged: (d) => _setButton(GamepadBtn.guide, d),
            ),
            const SizedBox(height: 16),
            _CenterPillBtn(isPs ? 'OPT' : 'MENU', (d) => _setButton(GamepadBtn.start, d)),
          ],
        ),

        // Right Side: Acrylic Face Buttons & Right Stick
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _AcrylicFaceCluster(isPs: isPs, size: clusterSize, onButton: _setButton),
              _RealisticThumbstick(
                label: isPs ? 'R3' : 'R',
                size: stickSize,
                accent: pColor,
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
        // Left Metal Brake Pedal + Handbrake
        Expanded(
          child: Column(
            children: [
              Expanded(
                flex: 3,
                child: _MetalPedalBtn(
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
                child: _MetalPedalBtn(
                  label: 'FREIN À MAIN',
                  accent: RootMoteTokens.amber,
                  onChanged: (down) => _setButton(GamepadBtn.b, down),
                ),
              ),
            ],
          ),
        ),

        // Center Motorsport Steering Wheel
        Expanded(
          flex: 2,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Transform.rotate(
                angle: _wheelAngle,
                child: SizedBox(
                  width: 164,
                  height: 164,
                  child: CustomPaint(
                    painter: _SteeringWheelPainter(),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _CenterPillBtn('VITESSE −', (d) => _setButton(GamepadBtn.lb, d)),
                  const SizedBox(width: 12),
                  _CenterPillBtn('VITESSE +', (d) => _setButton(GamepadBtn.rb, d)),
                ],
              ),
            ],
          ),
        ),

        // Right Metal Accelerator Pedal + Nitro
        Expanded(
          child: Column(
            children: [
              Expanded(
                flex: 3,
                child: _MetalPedalBtn(
                  label: 'GAZ',
                  accent: RootMoteTokens.signal,
                  onChanged: (down) {
                    _state.rt = down ? 255 : 0;
                    _emitState();
                  },
                ),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: _MetalPedalBtn(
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

class _SteeringWheelPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2 - 10;

    // Outer leather/carbon rim
    final rimPaint = Paint()
      ..color = const Color(0xFF1F242E)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 18;
    canvas.drawCircle(c, r, rimPaint);

    // Subtle rim border highlight
    final rimEdge = Paint()
      ..color = const Color(0xFF3A4458)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    canvas.drawCircle(c, r + 9, rimEdge);
    canvas.drawCircle(c, r - 9, rimEdge);

    // Red top-center motorsport marker
    final markerPaint = Paint()
      ..color = const Color(0xFFEF4444)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 18
      ..strokeCap = StrokeCap.butt;
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r),
      -math.pi / 2 - 0.12,
      0.24,
      false,
      markerPaint,
    );

    // 3 brushed aluminum spokes
    final spokePaint = Paint()
      ..color = const Color(0xFF2D3545)
      ..strokeWidth = 12
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(c, Offset(c.dx - r + 10, c.dy + 6), spokePaint);
    canvas.drawLine(c, Offset(c.dx + r - 10, c.dy + 6), spokePaint);
    canvas.drawLine(c, Offset(c.dx, c.dy + r - 10), spokePaint);

    // Center horn hub
    canvas.drawCircle(c, 26, Paint()..color = const Color(0xFF141820));
    canvas.drawCircle(
      c,
      26,
      Paint()
        ..color = RootMoteTokens.signal.withValues(alpha: 0.7)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _RealisticThumbstick extends StatefulWidget {
  final String label;
  final double size;
  final Color accent;
  final void Function(double x, double y) onMove;
  const _RealisticThumbstick({
    required this.label,
    required this.size,
    required this.accent,
    required this.onMove,
  });

  @override
  State<_RealisticThumbstick> createState() => _RealisticThumbstickState();
}

class _RealisticThumbstickState extends State<_RealisticThumbstick> {
  Offset _knob = Offset.zero;
  bool _active = false;

  void _update(Offset local) {
    final radius = widget.size / 2;
    final knobR = widget.size * 0.24;
    final center = Offset(radius, radius);
    var delta = local - center;
    final maxDist = radius - knobR;
    final dist = delta.distance;
    if (dist > maxDist && dist > 0) {
      delta = Offset(delta.dx / dist * maxDist, delta.dy / dist * maxDist);
    }
    setState(() {
      _knob = delta;
      _active = true;
    });
    widget.onMove(
      (delta.dx / maxDist).clamp(-1.0, 1.0),
      (delta.dy / maxDist).clamp(-1.0, 1.0),
    );
  }

  void _reset() {
    setState(() {
      _knob = Offset.zero;
      _active = false;
    });
    widget.onMove(0, 0);
  }

  @override
  Widget build(BuildContext context) {
    final capSize = widget.size * 0.48;
    return Listener(
      onPointerDown: (e) => _update(e.localPosition),
      onPointerMove: (e) => _update(e.localPosition),
      onPointerUp: (_) => _reset(),
      onPointerCancel: (_) => _reset(),
      child: Container(
        width: widget.size,
        height: widget.size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: const Color(0xFF0A0C10),
          border: Border.all(
            color: _active ? widget.accent.withValues(alpha: 0.65) : const Color(0xFF283142),
            width: 2,
          ),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            // Recessed travel ring
            Container(
              width: widget.size * 0.72,
              height: widget.size * 0.72,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xFF1A202C), width: 1.5),
              ),
            ),
            // Concave rubberized thumbcap
            Transform.translate(
              offset: _knob,
              child: Container(
                width: capSize,
                height: capSize,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const RadialGradient(
                    colors: [Color(0xFF1D222C), Color(0xFF323B4B), Color(0xFF1B202A)],
                    stops: [0.0, 0.72, 1.0],
                  ),
                  border: Border.all(
                    color: _active ? widget.accent : const Color(0xFF475569),
                    width: 2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.7),
                      offset: Offset(_knob.dx * 0.12, 4 + _knob.dy * 0.12),
                      blurRadius: 10,
                    ),
                  ],
                ),
                child: Text(
                  widget.label,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                    color: _active ? widget.accent : RootMoteTokens.textSecondary,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _UnifiedCrossDPad extends StatelessWidget {
  final void Function(int mask, bool pressed) onButton;
  const _UnifiedCrossDPad({required this.onButton});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 118,
      height: 118,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Recessed circular base
          Container(
            width: 116,
            height: 116,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: const Color(0xFF0A0C10),
              border: Border.all(color: const Color(0xFF232B3A)),
            ),
          ),
          // Joined cross arms
          Align(
            alignment: Alignment.topCenter,
            child: _CrossArm(
              icon: Icons.keyboard_arrow_up_rounded,
              radius: const BorderRadius.vertical(top: Radius.circular(8)),
              onChanged: (d) => onButton(GamepadBtn.dpadUp, d),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: _CrossArm(
              icon: Icons.keyboard_arrow_down_rounded,
              radius: const BorderRadius.vertical(bottom: Radius.circular(8)),
              onChanged: (d) => onButton(GamepadBtn.dpadDown, d),
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: _CrossArm(
              icon: Icons.keyboard_arrow_left_rounded,
              radius: const BorderRadius.horizontal(left: Radius.circular(8)),
              onChanged: (d) => onButton(GamepadBtn.dpadLeft, d),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: _CrossArm(
              icon: Icons.keyboard_arrow_right_rounded,
              radius: const BorderRadius.horizontal(right: Radius.circular(8)),
              onChanged: (d) => onButton(GamepadBtn.dpadRight, d),
            ),
          ),
          // Center concave pivot
          Container(
            width: 34,
            height: 34,
            decoration: const BoxDecoration(
              color: Color(0xFF1F2633),
            ),
            child: Center(
              child: Container(
                width: 14,
                height: 14,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Color(0xFF141820),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CrossArm extends StatefulWidget {
  final IconData icon;
  final BorderRadius radius;
  final ValueChanged<bool> onChanged;
  const _CrossArm({required this.icon, required this.radius, required this.onChanged});

  @override
  State<_CrossArm> createState() => _CrossArmState();
}

class _CrossArmState extends State<_CrossArm> {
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
        width: 38,
        height: 40,
        decoration: BoxDecoration(
          color: _down ? RootMoteTokens.signal : const Color(0xFF252D3D),
          borderRadius: widget.radius,
          border: Border.all(color: const Color(0xFF333E52), width: 1),
        ),
        child: Icon(
          widget.icon,
          size: 22,
          color: _down ? const Color(0xFF061B14) : RootMoteTokens.textPrimary,
        ),
      ),
    );
  }
}

class _AcrylicFaceCluster extends StatelessWidget {
  final bool isPs;
  final double size;
  final void Function(int mask, bool pressed) onButton;
  const _AcrylicFaceCluster({required this.isPs, required this.size, required this.onButton});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        children: [
          Align(
            alignment: Alignment.topCenter,
            child: _AcrylicFaceBtn(
              isPs ? '△' : 'Y',
              isPs ? const Color(0xFF10B981) : const Color(0xFFFBBF24),
              (d) => onButton(GamepadBtn.y, d),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: _AcrylicFaceBtn(
              isPs ? '✕' : 'A',
              isPs ? const Color(0xFF60A5FA) : const Color(0xFF22C55E),
              (d) => onButton(GamepadBtn.a, d),
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: _AcrylicFaceBtn(
              isPs ? '□' : 'X',
              isPs ? const Color(0xFFF472B6) : const Color(0xFF3B82F6),
              (d) => onButton(GamepadBtn.x, d),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: _AcrylicFaceBtn(
              isPs ? '○' : 'B',
              const Color(0xFFEF4444),
              (d) => onButton(GamepadBtn.b, d),
            ),
          ),
        ],
      ),
    );
  }
}

class _AcrylicFaceBtn extends StatefulWidget {
  final String label;
  final Color accent;
  final ValueChanged<bool> onChanged;
  const _AcrylicFaceBtn(this.label, this.accent, this.onChanged);

  @override
  State<_AcrylicFaceBtn> createState() => _AcrylicFaceBtnState();
}

class _AcrylicFaceBtnState extends State<_AcrylicFaceBtn> {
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
      child: AnimatedScale(
        scale: _down ? 0.92 : 1.0,
        duration: const Duration(milliseconds: 45),
        child: Container(
          width: 46,
          height: 46,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              center: const Alignment(-0.25, -0.35),
              colors: _down
                  ? [widget.accent, widget.accent.withValues(alpha: 0.7)]
                  : const [Color(0xFF2B3344), Color(0xFF131720)],
            ),
            border: Border.all(
              color: _down ? Colors.white : widget.accent.withValues(alpha: 0.85),
              width: 2,
            ),
            boxShadow: const [
              BoxShadow(
                color: Colors.black54,
                offset: Offset(0, 3),
                blurRadius: 6,
              ),
            ],
          ),
          child: Text(
            widget.label,
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 17,
              color: _down ? const Color(0xFF0A0D12) : widget.accent,
            ),
          ),
        ),
      ),
    );
  }
}

class _ShoulderTrigger extends StatefulWidget {
  final String label;
  final bool isLeft;
  final ValueChanged<bool> onChanged;
  const _ShoulderTrigger({required this.label, required this.isLeft, required this.onChanged});

  @override
  State<_ShoulderTrigger> createState() => _ShoulderTriggerState();
}

class _ShoulderTriggerState extends State<_ShoulderTrigger> {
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
        duration: const Duration(milliseconds: 45),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: _down ? RootMoteTokens.signal : const Color(0xFF232A38),
          borderRadius: BorderRadius.only(
            topLeft: Radius.circular(widget.isLeft ? 18 : 6),
            topRight: Radius.circular(widget.isLeft ? 6 : 18),
            bottomLeft: const Radius.circular(8),
            bottomRight: const Radius.circular(8),
          ),
          border: Border.all(
            color: _down ? RootMoteTokens.signal : const Color(0xFF39445A),
          ),
        ),
        child: Text(
          widget.label,
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 12,
            color: _down ? const Color(0xFF061B14) : RootMoteTokens.textPrimary,
          ),
        ),
      ),
    );
  }
}

class _ShoulderBumper extends StatefulWidget {
  final String label;
  final ValueChanged<bool> onChanged;
  const _ShoulderBumper({required this.label, required this.onChanged});

  @override
  State<_ShoulderBumper> createState() => _ShoulderBumperState();
}

class _ShoulderBumperState extends State<_ShoulderBumper> {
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
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: _down ? RootMoteTokens.signal : const Color(0xFF1A202B),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFF333E52)),
        ),
        child: Text(
          widget.label,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 11,
            color: _down ? const Color(0xFF061B14) : RootMoteTokens.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _GuideHomeBtn extends StatefulWidget {
  final String label;
  final Color accent;
  final ValueChanged<bool> onChanged;
  const _GuideHomeBtn({required this.label, required this.accent, required this.onChanged});

  @override
  State<_GuideHomeBtn> createState() => _GuideHomeBtnState();
}

class _GuideHomeBtnState extends State<_GuideHomeBtn> {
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
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: _down ? widget.accent : const Color(0xFF1C222E),
          border: Border.all(color: widget.accent, width: 2),
        ),
        child: Text(
          widget.label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w800,
            color: _down ? const Color(0xFF061B14) : widget.accent,
          ),
        ),
      ),
    );
  }
}

class _CenterPillBtn extends StatefulWidget {
  final String label;
  final ValueChanged<bool> onChanged;
  const _CenterPillBtn(this.label, this.onChanged);

  @override
  State<_CenterPillBtn> createState() => _CenterPillBtnState();
}

class _CenterPillBtnState extends State<_CenterPillBtn> {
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
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: _down ? RootMoteTokens.signal : const Color(0xFF1F2633),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0xFF333E52)),
        ),
        child: Text(
          widget.label,
          style: TextStyle(
            fontSize: 9,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.4,
            color: _down ? const Color(0xFF061B14) : RootMoteTokens.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _MetalPedalBtn extends StatefulWidget {
  final String label;
  final Color accent;
  final ValueChanged<bool> onChanged;
  const _MetalPedalBtn({required this.label, required this.accent, required this.onChanged});

  @override
  State<_MetalPedalBtn> createState() => _MetalPedalBtnState();
}

class _MetalPedalBtnState extends State<_MetalPedalBtn> {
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
        duration: const Duration(milliseconds: 45),
        width: double.infinity,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: _down
                ? [widget.accent, widget.accent.withValues(alpha: 0.7)]
                : [const Color(0xFF28303F), const Color(0xFF171C25)],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: widget.accent, width: 2),
        ),
        child: Text(
          widget.label,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 13,
            letterSpacing: 0.5,
            color: _down ? const Color(0xFF061B14) : Colors.white,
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
