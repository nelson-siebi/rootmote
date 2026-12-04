import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sensors_plus/sensors_plus.dart';

import '../core/client.dart';
import '../core/protocol.dart';
import '../core/theme.dart';

enum GamepadStyle { xbox, playstation, racing }

class GamepadProfile {
  String name;
  GamepadStyle style;
  double sensitivity;
  double deadzone;
  double scale;
  bool gyroEnabled;
  GyroMode gyroMode;
  bool showDpad;
  bool showRightStick;

  GamepadProfile({
    required this.name,
    required this.style,
    this.sensitivity = 1.0,
    this.deadzone = 0.08,
    this.scale = 1.0,
    this.gyroEnabled = false,
    this.gyroMode = GyroMode.rightStick,
    this.showDpad = true,
    this.showRightStick = true,
  });

  String get styleLabel => switch (style) {
    GamepadStyle.xbox => 'Xbox',
    GamepadStyle.playstation => 'DualSense',
    GamepadStyle.racing => 'Volant Course',
  };

  IconData get icon => switch (style) {
    GamepadStyle.xbox => Icons.sports_esports_rounded,
    GamepadStyle.playstation => Icons.gamepad_rounded,
    GamepadStyle.racing => Icons.directions_car_rounded,
  };
}

/// Hub Manettes : choisir, créer ou configurer une manette AVANT de jouer en plein écran Paysage.
class GamepadScreen extends StatefulWidget {
  final RootMoteClient client;
  const GamepadScreen({super.key, required this.client});

  @override
  State<GamepadScreen> createState() => _GamepadScreenState();
}

class _GamepadScreenState extends State<GamepadScreen> {
  final List<GamepadProfile> _profiles = [
    GamepadProfile(name: 'Xbox Series', style: GamepadStyle.xbox),
    GamepadProfile(
      name: 'PlayStation DualSense',
      style: GamepadStyle.playstation,
    ),
    GamepadProfile(
      name: 'Volant Course (Gyro)',
      style: GamepadStyle.racing,
      gyroEnabled: true,
    ),
  ];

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

  Future<void> _openProfileEditor({GamepadProfile? existing}) async {
    final draft =
        existing ??
        GamepadProfile(
          name: 'Ma Manette ${_profiles.length + 1}',
          style: GamepadStyle.xbox,
        );
    final nameCtrl = TextEditingController(text: draft.name);
    var style = draft.style;
    var sens = draft.sensitivity;
    var dz = draft.deadzone;
    var scale = draft.scale;
    var gyro = draft.gyroEnabled;
    var gyroMode = draft.gyroMode;
    var showDpad = draft.showDpad;
    var showRStick = draft.showRightStick;

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: RootMoteTokens.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            18,
            20,
            MediaQuery.of(ctx).viewInsets.bottom + 24,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  existing == null
                      ? 'Créer une manette'
                      : 'Configurer ${existing.name}',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'Nom du profil'),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Type de manette',
                  style: TextStyle(
                    fontSize: 12,
                    color: RootMoteTokens.textSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<GamepadStyle>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: GamepadStyle.xbox,
                        label: Text('Xbox'),
                      ),
                      ButtonSegment(
                        value: GamepadStyle.playstation,
                        label: Text('DualSense'),
                      ),
                      ButtonSegment(
                        value: GamepadStyle.racing,
                        label: Text('Volant'),
                      ),
                    ],
                    selected: {style},
                    onSelectionChanged: (s) => setModal(() => style = s.first),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    const Expanded(child: Text('Sensibilité')),
                    Text(
                      '${sens.toStringAsFixed(1)}×',
                      style: RootMoteTokens.tabular.copyWith(
                        color: RootMoteTokens.signal,
                      ),
                    ),
                  ],
                ),
                Slider(
                  value: sens,
                  min: 0.5,
                  max: 2.0,
                  divisions: 15,
                  onChanged: (v) => setModal(() => sens = v),
                ),
                Row(
                  children: [
                    const Expanded(child: Text('Zone morte')),
                    Text(
                      '${(dz * 100).round()}%',
                      style: RootMoteTokens.tabular.copyWith(
                        color: RootMoteTokens.signal,
                      ),
                    ),
                  ],
                ),
                Slider(
                  value: dz,
                  min: 0.0,
                  max: 0.25,
                  divisions: 10,
                  onChanged: (v) => setModal(() => dz = v),
                ),
                Row(
                  children: [
                    const Expanded(child: Text('Taille des boutons')),
                    Text(
                      '${(scale * 100).round()}%',
                      style: RootMoteTokens.tabular.copyWith(
                        color: RootMoteTokens.signal,
                      ),
                    ),
                  ],
                ),
                Slider(
                  value: scale,
                  min: 0.8,
                  max: 1.2,
                  divisions: 8,
                  onChanged: (v) => setModal(() => scale = v),
                ),
                if (style != GamepadStyle.racing) ...[
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Afficher la croix D-Pad'),
                    value: showDpad,
                    onChanged: (v) => setModal(() => showDpad = v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Afficher le stick droit'),
                    value: showRStick,
                    onChanged: (v) => setModal(() => showRStick = v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Activer la visée Gyroscope'),
                    value: gyro,
                    onChanged: (v) => setModal(() => gyro = v),
                  ),
                  if (gyro)
                    SegmentedButton<GyroMode>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(
                          value: GyroMode.rightStick,
                          label: Text('Gyro → Stick Droit'),
                        ),
                        ButtonSegment(
                          value: GyroMode.mouse,
                          label: Text('Gyro → Souris'),
                        ),
                      ],
                      selected: {gyroMode},
                      onSelectionChanged: (s) =>
                          setModal(() => gyroMode = s.first),
                    ),
                ],
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('Enregistrer le profil'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (saved == true && mounted) {
      setState(() {
        draft
          ..name = nameCtrl.text.trim().isEmpty
              ? draft.name
              : nameCtrl.text.trim()
          ..style = style
          ..sensitivity = sens
          ..deadzone = dz
          ..scale = scale
          ..gyroEnabled = gyro
          ..gyroMode = gyroMode
          ..showDpad = showDpad
          ..showRightStick = showRStick;
        if (existing == null) {
          _profiles.add(draft);
        }
      });
    }
    nameCtrl.dispose();
  }

  Future<void> _launchGamepad(GamepadProfile profile) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _GamepadFullscreenPage(
          client: widget.client,
          profile: profile,
          playerColor: _playerColor(widget.client.playerSlot),
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final slot = widget.client.playerSlot;
    final pColor = _playerColor(slot);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
      children: [
        // Clean Hub Header
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Manettes virtuelles',
                    style: TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Choisissez ou créez un profil avant de passer en plein écran Paysage.',
                    style: const TextStyle(
                      fontSize: 13,
                      color: RootMoteTokens.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: widget.client.regeneratePlayerName,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: pColor.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: pColor),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      widget.client.playerName,
                      style: RootMoteTokens.tabular.copyWith(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: pColor,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(Icons.casino_rounded, size: 14, color: pColor),
                  ],
                ),
              ),
            ),
          ],
        ),

        if (widget.client.isConnected && !widget.client.hasGamepad) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: RootMoteTokens.surfaceOf(context),
              borderRadius: BorderRadius.circular(RootMoteTokens.radiusControl),
              border: Border.all(
                color: RootMoteTokens.amber.withValues(alpha: 0.6),
              ),
            ),
            child: Text(
              'Mode Clavier/Souris (sans pilote) : ViGEmBus est absent sur ce PC. Pour jouer avec de vraies manettes Xbox J1–J4 (Blur, FIFA…), installez ViGEmBus sur votre PC Windows.',
              style: TextStyle(
                fontSize: 12,
                color: RootMoteTokens.textSecondaryOf(context),
              ),
            ),
          ),
        ],

        const SizedBox(height: 18),

        // Create New Custom Profile CTA
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(double.infinity, 48),
            side: BorderSide(color: RootMoteTokens.borderOf(context)),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(RootMoteTokens.radiusControl),
            ),
          ),
          onPressed: () => _openProfileEditor(),
          icon: const Icon(Icons.add_rounded),
          label: const Text('Créer une manette personnalisée'),
        ),

        const SizedBox(height: 16),

        // Profile Cards
        ..._profiles.asMap().entries.map((entry) {
          final idx = entry.key;
          final p = entry.value;
          return Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: RootMoteTokens.surface,
              borderRadius: BorderRadius.circular(RootMoteTokens.radiusSurface),
              border: Border.all(color: RootMoteTokens.border),
            ),
            child: Row(
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: RootMoteTokens.surfaceRaised,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(p.icon, color: RootMoteTokens.signal, size: 24),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        p.name,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${p.styleLabel} · ${p.sensitivity.toStringAsFixed(1)}×${p.gyroEnabled ? " · Gyro" : ""}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: RootMoteTokens.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Modifier',
                  icon: const Icon(
                    Icons.tune_rounded,
                    color: RootMoteTokens.textSecondary,
                  ),
                  onPressed: () => _openProfileEditor(existing: p),
                ),
                if (idx >= 3)
                  IconButton(
                    tooltip: 'Supprimer',
                    icon: const Icon(
                      Icons.delete_outline_rounded,
                      color: RootMoteTokens.danger,
                    ),
                    onPressed: () => setState(() => _profiles.removeAt(idx)),
                  ),
                const SizedBox(width: 4),
                FilledButton.icon(
                  onPressed: () => _launchGamepad(p),
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: const Text('Jouer'),
                ),
              ],
            ),
          );
        }),
      ],
    );
  }
}

/// True Fullscreen Immersive Landscape Gamepad (100% of screen, zero clipped controls!)
class _GamepadFullscreenPage extends StatefulWidget {
  final RootMoteClient client;
  final GamepadProfile profile;
  final Color playerColor;

  const _GamepadFullscreenPage({
    required this.client,
    required this.profile,
    required this.playerColor,
  });

  @override
  State<_GamepadFullscreenPage> createState() => _GamepadFullscreenPageState();
}

class _GamepadFullscreenPageState extends State<_GamepadFullscreenPage> {
  final GamepadState _state = GamepadState();
  double _wheelAngle = 0.0;
  StreamSubscription<GyroscopeEvent>? _gyroSub;
  StreamSubscription<AccelerometerEvent>? _accelSub;

  @override
  void initState() {
    super.initState();
    // Lock to immersive fullscreen landscape
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    _syncSensors();
  }

  void _syncSensors() {
    _gyroSub?.cancel();
    _accelSub?.cancel();
    _gyroSub = null;
    _accelSub = null;

    if (widget.profile.style == GamepadStyle.racing) {
      _accelSub =
          accelerometerEventStream(
            samplingPeriod: const Duration(milliseconds: 16),
          ).listen((ev) {
            final raw = (ev.y / 6.5).clamp(-1.0, 1.0);
            final steered = applyRadialDeadzone(raw, widget.profile.deadzone);
            _state.lx = (steered * 32767).round();
            _emit();
            if (mounted) setState(() => _wheelAngle = steered * 1.25);
          });
    } else if (widget.profile.gyroEnabled) {
      _gyroSub =
          gyroscopeEventStream(samplingPeriod: const Duration(milliseconds: 12))
              .listen((ev) {
                final s = widget.profile.sensitivity;
                final gx = (ev.x * 100 * s).round();
                final gy = (ev.y * 100 * s).round();
                final gz = (ev.z * 100 * s).round();
                if (gx.abs() > 2 || gy.abs() > 2 || gz.abs() > 2) {
                  widget.client.sendGyro(gx, gy, gz, widget.profile.gyroMode);
                }
              });
    }
  }

  @override
  void dispose() {
    _gyroSub?.cancel();
    _accelSub?.cancel();
    // Release all buttons on exit
    widget.client.sendGamepad(GamepadState());
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    super.dispose();
  }

  void _emit() => widget.client.sendGamepad(_state);

  void _setBtn(int mask, bool down) {
    if (down) {
      _state.buttons |= mask;
      if (widget.client.hapticsEnabled) HapticFeedback.lightImpact();
    } else {
      _state.buttons &= ~mask;
    }
    _emit();
  }

  void _openPauseMenu() {
    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: RootMoteTokens.surface,
          title: Text('${widget.profile.name} · ${widget.client.playerName}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.profile.style != GamepadStyle.racing)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Gyroscope'),
                  value: widget.profile.gyroEnabled,
                  onChanged: (v) {
                    setDlg(() => widget.profile.gyroEnabled = v);
                    _syncSensors();
                  },
                ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Vibrations (Haptique)'),
                value: widget.client.hapticsEnabled,
                onChanged: (v) =>
                    setDlg(() => widget.client.hapticsEnabled = v),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Reprendre'),
            ),
            FilledButton.tonal(
              onPressed: () {
                Navigator.pop(ctx);
                Navigator.pop(context);
              },
              child: const Text('Quitter la manette'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.profile;
    final isPs = p.style == GamepadStyle.playstation;

    return Scaffold(
      backgroundColor: const Color(0xFF0A0C10),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) {
            final h = box.maxHeight;
            final w = box.maxWidth;
            // Adaptive sizes guaranteed to fit ANY landscape phone without clipping!
            final stickSize = (h * 0.42 * p.scale).clamp(96.0, 154.0);
            final clusterSize = (h * 0.45 * p.scale).clamp(112.0, 166.0);
            final dpadSize = (h * 0.36 * p.scale).clamp(94.0, 134.0);

            return Stack(
              children: [
                // Main Ergonomic Chassis
                Positioned.fill(
                  child: Container(
                    margin: const EdgeInsets.all(6),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF171B23), Color(0xFF0E1117)],
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                      ),
                      borderRadius: BorderRadius.circular(28),
                      border: Border.all(
                        color: const Color(0xFF283142),
                        width: 1.5,
                      ),
                    ),
                    child: Column(
                      children: [
                        // Top Shoulder Row (Triggers + Bumpers + Discrete Pause Menu)
                        Row(
                          children: [
                            _ShoulderBtn(
                              label: isPs ? 'L2' : 'LT',
                              wide: true,
                              onChanged: (d) {
                                _state.lt = d ? 255 : 0;
                                _emit();
                              },
                            ),
                            const SizedBox(width: 8),
                            _ShoulderBtn(
                              label: isPs ? 'L1' : 'LB',
                              wide: false,
                              onChanged: (d) => _setBtn(GamepadBtn.lb, d),
                            ),
                            const Spacer(),
                            InkWell(
                              borderRadius: BorderRadius.circular(20),
                              onTap: _openPauseMenu,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: RootMoteTokens.surfaceRaised,
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(
                                    color: widget.playerColor.withValues(
                                      alpha: 0.7,
                                    ),
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.menu_rounded,
                                      size: 15,
                                      color: widget.playerColor,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      '${widget.client.playerName} · ${p.name}',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const Spacer(),
                            _ShoulderBtn(
                              label: isPs ? 'R1' : 'RB',
                              wide: false,
                              onChanged: (d) => _setBtn(GamepadBtn.rb, d),
                            ),
                            const SizedBox(width: 8),
                            _ShoulderBtn(
                              label: isPs ? 'R2' : 'RT',
                              wide: true,
                              onChanged: (d) {
                                _state.rt = d ? 255 : 0;
                                _emit();
                              },
                            ),
                          ],
                        ),

                        const SizedBox(height: 6),

                        // Playable Area
                        Expanded(
                          child: p.style == GamepadStyle.racing
                              ? _buildRacingFullscreen(h)
                              : _buildStandardFullscreen(
                                  isPs: isPs,
                                  w: w,
                                  stickSize: stickSize,
                                  clusterSize: clusterSize,
                                  dpadSize: dpadSize,
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildStandardFullscreen({
    required bool isPs,
    required double w,
    required double stickSize,
    required double clusterSize,
    required double dpadSize,
  }) {
    final p = widget.profile;

    return Row(
      children: [
        // Left Zone: Left Stick + Optional D-Pad side-by-side in landscape!
        Expanded(
          flex: 4,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _RealisticThumbstick(
                label: isPs ? 'L3' : 'L',
                size: stickSize,
                accent: widget.playerColor,
                onMove: (x, y) {
                  final sx = applyRadialDeadzone(x * p.sensitivity, p.deadzone);
                  final sy = applyRadialDeadzone(y * p.sensitivity, p.deadzone);
                  _state.lx = (sx * 32767).round();
                  _state.ly = (-sy * 32767).round();
                  _emit();
                },
              ),
              if (p.showDpad && w > 540)
                _UnifiedCrossDPad(size: dpadSize, onButton: _setBtn),
            ],
          ),
        ),

        // Center Menu Buttons
        Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _MiniPill(
              isPs ? 'SHARE' : 'VIEW',
              (d) => _setBtn(GamepadBtn.back, d),
            ),
            const SizedBox(height: 14),
            _MiniPill(
              isPs ? 'PS' : 'HOME',
              (d) => _setBtn(GamepadBtn.guide, d),
              accent: widget.playerColor,
            ),
            const SizedBox(height: 14),
            _MiniPill(
              isPs ? 'OPT' : 'MENU',
              (d) => _setBtn(GamepadBtn.start, d),
            ),
          ],
        ),

        // Right Zone: Optional Right Stick + Acrylic Face Cluster side-by-side!
        Expanded(
          flex: 4,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              if (p.showRightStick && w > 540)
                _RealisticThumbstick(
                  label: isPs ? 'R3' : 'R',
                  size: stickSize * 0.92,
                  accent: widget.playerColor,
                  onMove: (x, y) {
                    final sx = applyRadialDeadzone(
                      x * p.sensitivity,
                      p.deadzone,
                    );
                    final sy = applyRadialDeadzone(
                      y * p.sensitivity,
                      p.deadzone,
                    );
                    _state.rx = (sx * 32767).round();
                    _state.ry = (-sy * 32767).round();
                    _emit();
                  },
                ),
              _AcrylicFaceCluster(
                isPs: isPs,
                size: clusterSize,
                onButton: _setBtn,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildRacingFullscreen(double h) {
    final wheelSize = (h * 0.65).clamp(130.0, 210.0);
    return Row(
      children: [
        Expanded(
          child: Column(
            children: [
              Expanded(
                flex: 3,
                child: _MetalPedal(
                  label: 'FREIN',
                  accent: RootMoteTokens.danger,
                  onChanged: (d) {
                    _state.lt = d ? 255 : 0;
                    _emit();
                  },
                ),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: _MetalPedal(
                  label: 'FREIN À MAIN',
                  accent: RootMoteTokens.amber,
                  onChanged: (d) => _setBtn(GamepadBtn.b, d),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          flex: 2,
          child: Center(
            child: Transform.rotate(
              angle: _wheelAngle,
              child: SizedBox(
                width: wheelSize,
                height: wheelSize,
                child: CustomPaint(painter: _SteeringWheelPainter()),
              ),
            ),
          ),
        ),
        Expanded(
          child: Column(
            children: [
              Expanded(
                flex: 3,
                child: _MetalPedal(
                  label: 'GAZ',
                  accent: RootMoteTokens.signal,
                  onChanged: (d) {
                    _state.rt = d ? 255 : 0;
                    _emit();
                  },
                ),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: _MetalPedal(
                  label: 'NITRO',
                  accent: const Color(0xFF38BDF8),
                  onChanged: (d) => _setBtn(GamepadBtn.a, d),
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
    final r = size.width / 2 - 12;

    canvas.drawCircle(
      c,
      r,
      Paint()
        ..color = const Color(0xFF1F242E)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 20,
    );
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r),
      -math.pi / 2 - 0.14,
      0.28,
      false,
      Paint()
        ..color = const Color(0xFFEF4444)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 20,
    );
    final spoke = Paint()
      ..color = const Color(0xFF2D3545)
      ..strokeWidth = 12
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(c, Offset(c.dx - r + 10, c.dy + 6), spoke);
    canvas.drawLine(c, Offset(c.dx + r - 10, c.dy + 6), spoke);
    canvas.drawLine(c, Offset(c.dx, c.dy + r - 10), spoke);
    canvas.drawCircle(c, 26, Paint()..color = const Color(0xFF141820));
    canvas.drawCircle(
      c,
      26,
      Paint()
        ..color = RootMoteTokens.signal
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
            color: _active
                ? widget.accent.withValues(alpha: 0.7)
                : const Color(0xFF283142),
            width: 2,
          ),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Transform.translate(
              offset: _knob,
              child: Container(
                width: capSize,
                height: capSize,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const RadialGradient(
                    colors: [
                      Color(0xFF1D222C),
                      Color(0xFF323B4B),
                      Color(0xFF1B202A),
                    ],
                    stops: [0.0, 0.72, 1.0],
                  ),
                  border: Border.all(
                    color: _active ? widget.accent : const Color(0xFF475569),
                    width: 2,
                  ),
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
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                    color: _active
                        ? widget.accent
                        : RootMoteTokens.textSecondary,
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
  final double size;
  final void Function(int mask, bool pressed) onButton;
  const _UnifiedCrossDPad({required this.size, required this.onButton});

  @override
  Widget build(BuildContext context) {
    final arm = size * 0.34;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: const Color(0xFF0A0C10),
              border: Border.all(color: const Color(0xFF232B3A)),
            ),
          ),
          Align(
            alignment: Alignment.topCenter,
            child: _CrossArm(
              arm,
              Icons.keyboard_arrow_up_rounded,
              (d) => onButton(GamepadBtn.dpadUp, d),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: _CrossArm(
              arm,
              Icons.keyboard_arrow_down_rounded,
              (d) => onButton(GamepadBtn.dpadDown, d),
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: _CrossArm(
              arm,
              Icons.keyboard_arrow_left_rounded,
              (d) => onButton(GamepadBtn.dpadLeft, d),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: _CrossArm(
              arm,
              Icons.keyboard_arrow_right_rounded,
              (d) => onButton(GamepadBtn.dpadRight, d),
            ),
          ),
          Container(
            width: arm * 0.85,
            height: arm * 0.85,
            color: const Color(0xFF1F2633),
          ),
        ],
      ),
    );
  }
}

class _CrossArm extends StatefulWidget {
  final double size;
  final IconData icon;
  final ValueChanged<bool> onChanged;
  const _CrossArm(this.size, this.icon, this.onChanged);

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
        width: widget.size,
        height: widget.size,
        decoration: BoxDecoration(
          color: _down ? RootMoteTokens.signal : const Color(0xFF252D3D),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Icon(
          widget.icon,
          size: widget.size * 0.65,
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
  const _AcrylicFaceCluster({
    required this.isPs,
    required this.size,
    required this.onButton,
  });

  @override
  Widget build(BuildContext context) {
    final btnSize = (size * 0.34).clamp(40.0, 56.0);
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        children: [
          Align(
            alignment: Alignment.topCenter,
            child: _AcrylicBtn(
              btnSize,
              isPs ? '△' : 'Y',
              isPs ? const Color(0xFF10B981) : const Color(0xFFFBBF24),
              (d) => onButton(GamepadBtn.y, d),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: _AcrylicBtn(
              btnSize,
              isPs ? '✕' : 'A',
              isPs ? const Color(0xFF60A5FA) : const Color(0xFF22C55E),
              (d) => onButton(GamepadBtn.a, d),
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: _AcrylicBtn(
              btnSize,
              isPs ? '□' : 'X',
              isPs ? const Color(0xFFF472B6) : const Color(0xFF3B82F6),
              (d) => onButton(GamepadBtn.x, d),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: _AcrylicBtn(
              btnSize,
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

class _AcrylicBtn extends StatefulWidget {
  final double size;
  final String label;
  final Color accent;
  final ValueChanged<bool> onChanged;
  const _AcrylicBtn(this.size, this.label, this.accent, this.onChanged);

  @override
  State<_AcrylicBtn> createState() => _AcrylicBtnState();
}

class _AcrylicBtnState extends State<_AcrylicBtn> {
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
        scale: _down ? 0.91 : 1.0,
        duration: const Duration(milliseconds: 45),
        child: Container(
          width: widget.size,
          height: widget.size,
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
              color: _down
                  ? Colors.white
                  : widget.accent.withValues(alpha: 0.85),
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
              fontSize: widget.size * 0.38,
              color: _down ? const Color(0xFF0A0D12) : widget.accent,
            ),
          ),
        ),
      ),
    );
  }
}

class _ShoulderBtn extends StatefulWidget {
  final String label;
  final bool wide;
  final ValueChanged<bool> onChanged;
  const _ShoulderBtn({
    required this.label,
    required this.wide,
    required this.onChanged,
  });

  @override
  State<_ShoulderBtn> createState() => _ShoulderBtnState();
}

class _ShoulderBtnState extends State<_ShoulderBtn> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) {
        setState(() => _down = true);
        widget.onChanged(true);
        HapticFeedback.lightImpact();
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
        padding: EdgeInsets.symmetric(
          horizontal: widget.wide ? 22 : 16,
          vertical: 8,
        ),
        decoration: BoxDecoration(
          color: _down ? RootMoteTokens.signal : const Color(0xFF232A38),
          borderRadius: BorderRadius.circular(12),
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

class _MiniPill extends StatefulWidget {
  final String label;
  final ValueChanged<bool> onChanged;
  final Color? accent;
  const _MiniPill(this.label, this.onChanged, {this.accent});

  @override
  State<_MiniPill> createState() => _MiniPillState();
}

class _MiniPillState extends State<_MiniPill> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.accent ?? RootMoteTokens.signal;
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
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: _down ? c : const Color(0xFF1F2633),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: widget.accent ?? const Color(0xFF333E52)),
        ),
        child: Text(
          widget.label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            color: _down
                ? const Color(0xFF061B14)
                : (widget.accent ?? RootMoteTokens.textSecondary),
          ),
        ),
      ),
    );
  }
}

class _MetalPedal extends StatefulWidget {
  final String label;
  final Color accent;
  final ValueChanged<bool> onChanged;
  const _MetalPedal({
    required this.label,
    required this.accent,
    required this.onChanged,
  });

  @override
  State<_MetalPedal> createState() => _MetalPedalState();
}

class _MetalPedalState extends State<_MetalPedal> {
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
          color: _down ? widget.accent : const Color(0xFF1B212C),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: widget.accent, width: 2),
        ),
        child: Text(
          widget.label,
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 13,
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
