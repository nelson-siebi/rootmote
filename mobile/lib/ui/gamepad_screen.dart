import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/client.dart';
import '../core/protocol.dart';
import '../core/theme.dart';

enum GamepadStyle { xbox, playstation, racing }

class ButtonCustomConfig {
  double scale;
  double opacity;
  bool visible;
  bool turbo;
  bool toggle;

  ButtonCustomConfig({
    this.scale = 1.0,
    this.opacity = 1.0,
    this.visible = true,
    this.turbo = false,
    this.toggle = false,
  });

  bool get isDefault =>
      scale == 1.0 && opacity == 1.0 && visible && !turbo && !toggle;

  Map<String, dynamic> toJson() => {
    'scale': scale,
    'opacity': opacity,
    'visible': visible,
    'turbo': turbo,
    'toggle': toggle,
  };

  factory ButtonCustomConfig.fromJson(Map<String, dynamic> j) =>
      ButtonCustomConfig(
        scale: (j['scale'] as num?)?.toDouble() ?? 1.0,
        opacity: (j['opacity'] as num?)?.toDouble() ?? 1.0,
        visible: j['visible'] as bool? ?? true,
        turbo: j['turbo'] as bool? ?? false,
        toggle: j['toggle'] as bool? ?? false,
      );
}

const List<String> kConfigurableGamepadButtons = [
  'A',
  'B',
  'X',
  'Y',
  'LB',
  'RB',
  'LT',
  'RT',
  'L3',
  'R3',
  'Start',
  'Back',
  'Guide',
  'D-Pad',
];

class GamepadProfile {
  String name;
  GamepadStyle style;
  double sensitivity;
  double deadzone;
  double leftSensitivity;
  double rightSensitivity;
  double leftDeadzone;
  double rightDeadzone;
  double scale;
  bool gyroEnabled;
  GyroMode gyroMode;
  bool showDpad;
  bool showRightStick;
  Map<String, ButtonCustomConfig> buttonConfigs;

  GamepadProfile({
    required this.name,
    required this.style,
    this.sensitivity = 1.0,
    this.deadzone = 0.08,
    double? leftSensitivity,
    double? rightSensitivity,
    double? leftDeadzone,
    double? rightDeadzone,
    this.scale = 1.0,
    this.gyroEnabled = false,
    this.gyroMode = GyroMode.rightStick,
    this.showDpad = true,
    this.showRightStick = true,
    Map<String, ButtonCustomConfig>? buttonConfigs,
  }) : leftSensitivity = leftSensitivity ?? sensitivity,
       rightSensitivity = rightSensitivity ?? sensitivity,
       leftDeadzone = leftDeadzone ?? deadzone,
       rightDeadzone = rightDeadzone ?? deadzone,
       buttonConfigs = buttonConfigs ?? {};

  ButtonCustomConfig buttonConfigFor(String id) =>
      buttonConfigs[id] ?? ButtonCustomConfig();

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

  Map<String, dynamic> toJson() => {
    'name': name,
    'style': style.name,
    'sensitivity': sensitivity,
    'deadzone': deadzone,
    'leftSensitivity': leftSensitivity,
    'rightSensitivity': rightSensitivity,
    'leftDeadzone': leftDeadzone,
    'rightDeadzone': rightDeadzone,
    'scale': scale,
    'gyroEnabled': gyroEnabled,
    'gyroMode': gyroMode.name,
    'showDpad': showDpad,
    'showRightStick': showRightStick,
    'buttonConfigs': buttonConfigs.map((k, v) => MapEntry(k, v.toJson())),
  };

  factory GamepadProfile.fromJson(Map<String, dynamic> j) {
    final sens = (j['sensitivity'] as num?)?.toDouble() ?? 1.0;
    final dz = (j['deadzone'] as num?)?.toDouble() ?? 0.08;
    final rawBtns = j['buttonConfigs'] as Map<String, dynamic>? ?? {};
    final btns = <String, ButtonCustomConfig>{};
    rawBtns.forEach((k, v) {
      if (v is Map) {
        btns[k] = ButtonCustomConfig.fromJson(Map<String, dynamic>.from(v));
      }
    });
    return GamepadProfile(
      name: j['name'] as String? ?? 'Profil',
      style: GamepadStyle.values.firstWhere(
        (s) => s.name == j['style'],
        orElse: () => GamepadStyle.xbox,
      ),
      sensitivity: sens,
      deadzone: dz,
      leftSensitivity: (j['leftSensitivity'] as num?)?.toDouble() ?? sens,
      rightSensitivity: (j['rightSensitivity'] as num?)?.toDouble() ?? sens,
      leftDeadzone: (j['leftDeadzone'] as num?)?.toDouble() ?? dz,
      rightDeadzone: (j['rightDeadzone'] as num?)?.toDouble() ?? dz,
      scale: (j['scale'] as num?)?.toDouble() ?? 1.0,
      gyroEnabled: j['gyroEnabled'] as bool? ?? false,
      gyroMode: GyroMode.values.firstWhere(
        (m) => m.name == j['gyroMode'],
        orElse: () => GyroMode.rightStick,
      ),
      showDpad: j['showDpad'] as bool? ?? true,
      showRightStick: j['showRightStick'] as bool? ?? true,
      buttonConfigs: btns,
    );
  }
}

/// Hub Manettes : choisir, créer ou configurer une manette AVANT de jouer en plein écran Paysage.
class GamepadScreen extends StatefulWidget {
  final RootMoteClient client;
  const GamepadScreen({super.key, required this.client});

  @override
  State<GamepadScreen> createState() => _GamepadScreenState();
}

class _GamepadScreenState extends State<GamepadScreen> {
  static const _kProfilesKey = 'rm_gamepad_profiles_v1';
  List<GamepadProfile> _profiles = [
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

  @override
  void initState() {
    super.initState();
    _loadProfiles();
  }

  Future<void> _loadProfiles() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kProfilesKey);
      if (raw != null && raw.isNotEmpty) {
        final list = (jsonDecode(raw) as List)
            .map((e) => GamepadProfile.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
        if (list.isNotEmpty && mounted) {
          setState(() => _profiles = list);
        }
      }
    } catch (_) {}
  }

  Future<void> _saveProfiles() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _kProfilesKey,
        jsonEncode(_profiles.map((p) => p.toJson()).toList()),
      );
    } catch (_) {}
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
      backgroundColor: RootMoteTokens.surfaceOf(context),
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
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () => _openPerButtonConfigSheet(draft),
                    icon: const Icon(Icons.tune_rounded),
                    label: Text(
                      'Configurer chaque bouton (${draft.buttonConfigs.length} modifié(s))',
                    ),
                  ),
                ),
                const SizedBox(height: 12),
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
      await _saveProfiles();
    }
    nameCtrl.dispose();
  }

  Future<void> _openPerButtonConfigSheet(GamepadProfile profile) async {
    String selectedBtn = kConfigurableGamepadButtons.first;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: RootMoteTokens.surfaceOf(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) {
          final cfg = profile.buttonConfigs.putIfAbsent(
            selectedBtn,
            () => ButtonCustomConfig(),
          );
          return Padding(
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
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Configuration bouton par bouton',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          setModal(() {
                            profile.buttonConfigs.remove(selectedBtn);
                          });
                        },
                        child: const Text('Réinitialiser'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: kConfigurableGamepadButtons.map((btn) {
                      final isSel = btn == selectedBtn;
                      final custom = profile.buttonConfigs[btn];
                      final modified = custom != null && !custom.isDefault;
                      return ChoiceChip(
                        label: Text(modified ? '$btn •' : btn),
                        selected: isSel,
                        onSelected: (_) => setModal(() => selectedBtn = btn),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 16),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('Afficher le bouton $selectedBtn'),
                    value: cfg.visible,
                    onChanged: (v) => setModal(() => cfg.visible = v),
                  ),
                  Row(
                    children: [
                      const Expanded(child: Text('Taille individuelle')),
                      Text(
                        '${(cfg.scale * 100).round()}%',
                        style: RootMoteTokens.tabular.copyWith(
                          color: RootMoteTokens.signalOf(ctx),
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    value: cfg.scale.clamp(0.6, 1.6),
                    min: 0.6,
                    max: 1.6,
                    divisions: 10,
                    onChanged: (v) => setModal(() => cfg.scale = v),
                  ),
                  Row(
                    children: [
                      const Expanded(child: Text('Opacité')),
                      Text(
                        '${(cfg.opacity * 100).round()}%',
                        style: RootMoteTokens.tabular.copyWith(
                          color: RootMoteTokens.signalOf(ctx),
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    value: cfg.opacity.clamp(0.2, 1.0),
                    min: 0.2,
                    max: 1.0,
                    divisions: 8,
                    onChanged: (v) => setModal(() => cfg.opacity = v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Mode Turbo (auto-fire)'),
                    subtitle: const Text('Répète l’appui tant que maintenu'),
                    value: cfg.turbo,
                    onChanged: (v) => setModal(() => cfg.turbo = v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Mode Maintien (toggle)'),
                    subtitle: const Text('Un appui active, un autre relâche'),
                    value: cfg.toggle,
                    onChanged: (v) => setModal(() => cfg.toggle = v),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () {
                        profile.buttonConfigs.removeWhere((_, v) => v.isDefault);
                        Navigator.pop(ctx);
                      },
                      child: const Text('Valider ce bouton'),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _launchGamepad(GamepadProfile profile, {bool editOnOpen = false}) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _GamepadFullscreenPage(
          client: widget.client,
          profile: profile,
          playerColor: _playerColor(widget.client.playerSlot),
          editOnOpen: editOnOpen,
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
                    color: RootMoteTokens.surfaceRaisedOf(context),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(p.icon, color: RootMoteTokens.signalOf(context), size: 24),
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
                        style: TextStyle(
                          fontSize: 12,
                          color: RootMoteTokens.textSecondaryOf(context),
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Personnaliser les touches',
                  icon: Icon(
                    Icons.dashboard_customize_rounded,
                    color: RootMoteTokens.signalOf(context),
                  ),
                  onPressed: () => _launchGamepad(p, editOnOpen: true),
                ),
                IconButton(
                  tooltip: 'Paramètres du profil',
                  icon: Icon(
                    Icons.tune_rounded,
                    color: RootMoteTokens.textSecondaryOf(context),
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
                    onPressed: () {
                      setState(() => _profiles.removeAt(idx));
                      _saveProfiles();
                    },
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
  final bool editOnOpen;

  const _GamepadFullscreenPage({
    required this.client,
    required this.profile,
    required this.playerColor,
    this.editOnOpen = false,
  });

  @override
  State<_GamepadFullscreenPage> createState() => _GamepadFullscreenPageState();
}

class GamepadControlItem {
  String id;
  String kind; // stickL, stickR, dpad, cluster, wheel, pedal, button
  String label;
  String action; // a, b, x, y, lb, rb, lt, rt, start, back, guide, stickL, stickR, dpad, cluster, wheel
  double x; // 0..1 normalized center X
  double y; // 0..1 normalized center Y
  double w; // 0.04..0.55 normalized width
  double h; // 0.05..0.9 normalized height
  double innerScale; // 0.5..1.5 inner element scale
  double spacing; // 0..16 inner padding/margin
  int colorHex;

  GamepadControlItem({
    required this.id,
    required this.kind,
    required this.label,
    required this.action,
    required this.x,
    required this.y,
    required this.w,
    required this.h,
    this.innerScale = 1.0,
    this.spacing = 2.0,
    this.colorHex = 0xFF00E599,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind,
    'label': label,
    'action': action,
    'x': x,
    'y': y,
    'w': w,
    'h': h,
    'innerScale': innerScale,
    'spacing': spacing,
    'colorHex': colorHex,
  };

  factory GamepadControlItem.fromJson(Map<String, dynamic> j) => GamepadControlItem(
    id: j['id'] as String? ?? 'btn_${DateTime.now().microsecondsSinceEpoch}',
    kind: j['kind'] as String? ?? 'button',
    label: j['label'] as String? ?? 'A',
    action: j['action'] as String? ?? 'a',
    x: (j['x'] as num?)?.toDouble() ?? 0.5,
    y: (j['y'] as num?)?.toDouble() ?? 0.5,
    w: (j['w'] as num?)?.toDouble() ?? 0.14,
    h: (j['h'] as num?)?.toDouble() ?? 0.20,
    innerScale: (j['innerScale'] as num?)?.toDouble() ?? 1.0,
    spacing: (j['spacing'] as num?)?.toDouble() ?? 2.0,
    colorHex: (j['colorHex'] as num?)?.toInt() ?? 0xFF00E599,
  );

  static List<GamepadControlItem> defaultsFor(GamepadProfile p, Color playerColor) {
    final accent = playerColor.toARGB32();
    if (p.style == GamepadStyle.racing) {
      return [
        GamepadControlItem(id: 'brake', kind: 'pedal', label: 'FREIN', action: 'lt', x: 0.14, y: 0.34, w: 0.22, h: 0.52, colorHex: 0xFFF87171),
        GamepadControlItem(id: 'drift', kind: 'pedal', label: 'DRIFT', action: 'b', x: 0.14, y: 0.78, w: 0.22, h: 0.24, colorHex: 0xFFF59E0B),
        GamepadControlItem(id: 'wheel', kind: 'wheel', label: 'VOLANT', action: 'wheel', x: 0.50, y: 0.45, w: 0.32, h: 0.64, colorHex: accent),
        GamepadControlItem(id: 'start', kind: 'button', label: 'MENU', action: 'start', x: 0.50, y: 0.87, w: 0.12, h: 0.13, colorHex: 0xFF94A3B8),
        GamepadControlItem(id: 'gas', kind: 'pedal', label: 'GAZ', action: 'rt', x: 0.86, y: 0.34, w: 0.22, h: 0.52, colorHex: 0xFF00E599),
        GamepadControlItem(id: 'nitro', kind: 'pedal', label: 'NITRO', action: 'a', x: 0.86, y: 0.78, w: 0.22, h: 0.24, colorHex: 0xFF38BDF8),
      ];
    }
    final isPs = p.style == GamepadStyle.playstation;
    final items = <GamepadControlItem>[
      GamepadControlItem(id: 'stickL', kind: 'stickL', label: isPs ? 'L3' : 'L', action: 'stickL', x: 0.14, y: 0.48, w: 0.22, h: 0.48, colorHex: accent),
    ];
    if (p.showDpad) {
      items.add(GamepadControlItem(id: 'dpad', kind: 'dpad', label: 'D-PAD', action: 'dpad', x: 0.34, y: 0.56, w: 0.18, h: 0.40, colorHex: 0xFF94A3B8));
    }
    items.addAll([
      GamepadControlItem(id: 'back', kind: 'button', label: isPs ? 'SHARE' : 'VIEW', action: 'back', x: 0.50, y: 0.24, w: 0.10, h: 0.13, colorHex: 0xFF94A3B8),
      GamepadControlItem(id: 'guide', kind: 'button', label: isPs ? 'PS' : 'HOME', action: 'guide', x: 0.50, y: 0.50, w: 0.10, h: 0.13, colorHex: accent),
      GamepadControlItem(id: 'start', kind: 'button', label: isPs ? 'OPT' : 'MENU', action: 'start', x: 0.50, y: 0.76, w: 0.10, h: 0.13, colorHex: 0xFF94A3B8),
    ]);
    if (p.showRightStick) {
      items.add(GamepadControlItem(id: 'stickR', kind: 'stickR', label: isPs ? 'R3' : 'R', action: 'stickR', x: 0.66, y: 0.56, w: 0.20, h: 0.44, colorHex: accent));
    }
    items.add(GamepadControlItem(id: 'cluster', kind: 'cluster', label: 'ABXY', action: 'cluster', x: 0.86, y: 0.48, w: 0.23, h: 0.50, colorHex: accent));
    return items;
  }
}

class _GamepadFullscreenPageState extends State<_GamepadFullscreenPage> {
  final GamepadState _state = GamepadState();
  double _wheelAngle = 0.0;
  StreamSubscription<GyroscopeEvent>? _gyroSub;
  StreamSubscription<AccelerometerEvent>? _accelSub;
  List<GamepadControlItem> _items = [];
  bool _editMode = false;
  String? _selectedId;

  String get _storageKey =>
      'rm_gamepad_layout_${widget.profile.style.name}_${widget.profile.name}';

  @override
  void initState() {
    super.initState();
    // Lock to immersive fullscreen landscape
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    _items = GamepadControlItem.defaultsFor(widget.profile, widget.playerColor);
    _editMode = widget.editOnOpen;
    _loadCustomLayout();
    _syncSensors();
  }

  Future<void> _loadCustomLayout() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final list = (jsonDecode(raw) as List)
            .map((e) => GamepadControlItem.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
        if (list.isNotEmpty && mounted) {
          setState(() => _items = list);
        }
      } catch (_) {}
    }
  }

  Future<void> _saveCustomLayout() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _storageKey,
      jsonEncode(_items.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> _resetCustomLayout() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_storageKey);
    setState(() {
      _items = GamepadControlItem.defaultsFor(widget.profile, widget.playerColor);
      _selectedId = null;
    });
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
    for (final t in _turboTimers.values) {
      t.cancel();
    }
    _turboTimers.clear();
    _toggledBtns.clear();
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

  final Map<String, Timer> _turboTimers = {};
  final Set<String> _toggledBtns = {};

  void _setBtnCfg(String id, int mask, bool down) {
    final cfg = widget.profile.buttonConfigFor(id);
    if (cfg.toggle) {
      if (!down) return;
      if (_toggledBtns.remove(id)) {
        _setBtn(mask, false);
      } else {
        _toggledBtns.add(id);
        _setBtn(mask, true);
      }
      return;
    }
    if (cfg.turbo) {
      _turboTimers.remove(id)?.cancel();
      if (down) {
        var on = true;
        _setBtn(mask, true);
        _turboTimers[id] = Timer.periodic(
          const Duration(milliseconds: 65),
          (_) {
            on = !on;
            _setBtn(mask, on);
          },
        );
      } else {
        _setBtn(mask, false);
      }
      return;
    }
    _setBtn(mask, down);
  }

  Widget _wrapBtnCfg(String id, Widget child) {
    final cfg = widget.profile.buttonConfigFor(id);
    if (!cfg.visible && !_editMode) {
      return const SizedBox.shrink();
    }
    Widget out = child;
    if (cfg.scale != 1.0) {
      out = Transform.scale(scale: cfg.scale.clamp(0.6, 1.6), child: out);
    }
    if (cfg.opacity < 1.0) {
      out = Opacity(opacity: cfg.opacity.clamp(0.2, 1.0), child: out);
    }
    return out;
  }

  void _openPauseMenu() {
    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: RootMoteTokens.surfaceOf(context),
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
        child: Stack(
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
                            if (_editMode) ...[
                              FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                  minimumSize: const Size(0, 30),
                                ),
                                onPressed: _addNewControlDialog,
                                icon: const Icon(Icons.add_rounded, size: 15),
                                label: const Text('Touche', style: TextStyle(fontSize: 11)),
                              ),
                              const SizedBox(width: 6),
                              OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                  minimumSize: const Size(0, 30),
                                ),
                                onPressed: _resetCustomLayout,
                                child: const Text('Réinitialiser', style: TextStyle(fontSize: 11)),
                              ),
                              const SizedBox(width: 6),
                              FilledButton.tonal(
                                style: FilledButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                  minimumSize: const Size(0, 30),
                                ),
                                onPressed: () async {
                                  await _saveCustomLayout();
                                  if (mounted) {
                                    setState(() {
                                      _editMode = false;
                                      _selectedId = null;
                                    });
                                  }
                                },
                                child: const Text('Sauver', style: TextStyle(fontSize: 11)),
                              ),
                            ] else ...[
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
                              const SizedBox(width: 6),
                              IconButton(
                                tooltip: 'Personnaliser les touches',
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                icon: Icon(Icons.tune_rounded, size: 17, color: widget.playerColor),
                                onPressed: () => setState(() => _editMode = true),
                              ),
                            ],
                            const Spacer(),
                            _wrapBtnCfg(
                              'RB',
                              _ShoulderBtn(
                                label: isPs ? 'R1' : 'RB',
                                wide: false,
                                onChanged: (d) => _setBtnCfg('RB', GamepadBtn.rb, d),
                              ),
                            ),
                            const SizedBox(width: 8),
                            _wrapBtnCfg(
                              'RT',
                              _ShoulderBtn(
                                label: isPs ? 'R2' : 'RT',
                                wide: true,
                                onChanged: (d) {
                                  _state.rt = d ? 255 : 0;
                                  _emit();
                                },
                              ),
                            ),
                          ],
                        ),

                        const SizedBox(height: 6),

                        // Playable / Customizable Area
                        Expanded(
                          child: LayoutBuilder(
                            builder: (ctx, playBox) => _buildCustomCanvas(
                              isPs: isPs,
                              cw: playBox.maxWidth,
                              ch: playBox.maxHeight,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }

  void _triggerAction(String action, bool down) {
    if (action.contains('+')) {
      for (final part in action.split('+')) {
        _triggerSingleAction(part.trim(), down);
      }
    } else {
      _triggerSingleAction(action, down);
    }
  }

  void _triggerSingleAction(String action, bool down) {
    switch (action) {
      case 'a':
        _setBtn(GamepadBtn.a, down);
      case 'b':
        _setBtn(GamepadBtn.b, down);
      case 'x':
        _setBtn(GamepadBtn.x, down);
      case 'y':
        _setBtn(GamepadBtn.y, down);
      case 'lb':
        _setBtn(GamepadBtn.lb, down);
      case 'rb':
        _setBtn(GamepadBtn.rb, down);
      case 'start':
        _setBtn(GamepadBtn.start, down);
      case 'back':
        _setBtn(GamepadBtn.back, down);
      case 'guide':
        _setBtn(GamepadBtn.guide, down);
      case 'lt':
        _state.lt = down ? 255 : 0;
        if (down && widget.client.hapticsEnabled) HapticFeedback.lightImpact();
        _emit();
      case 'rt':
        _state.rt = down ? 255 : 0;
        if (down && widget.client.hapticsEnabled) HapticFeedback.lightImpact();
        _emit();
    }
  }

  Widget _buildCustomCanvas({
    required bool isPs,
    required double cw,
    required double ch,
  }) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        if (_editMode)
          Positioned(
            top: 4,
            left: 0,
            right: 0,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Text(
                  'Glissez pour déplacer · Touchez pour modifier/étirer/supprimer',
                  style: TextStyle(fontSize: 10.5, color: Colors.white70),
                ),
              ),
            ),
          ),
        for (final item in _items) _buildPositionedItem(item, isPs, cw, ch),
      ],
    );
  }

  Widget _buildPositionedItem(
    GamepadControlItem item,
    bool isPs,
    double cw,
    double ch,
  ) {
    final pxW = (item.w * cw).clamp(28.0, cw * 0.75).toDouble();
    final pxH = (item.h * ch).clamp(26.0, ch * 0.92).toDouble();
    final left = (item.x * cw - pxW / 2).clamp(0.0, math.max(0.0, cw - pxW)).toDouble();
    final top = (item.y * ch - pxH / 2).clamp(0.0, math.max(0.0, ch - pxH)).toDouble();
    final isSelected = _editMode && _selectedId == item.id;

    Widget child = Padding(
      padding: EdgeInsets.all(item.spacing),
      child: Transform.scale(
        scale: item.innerScale,
        child: _renderControl(
          item,
          isPs,
          math.max(18.0, pxW - item.spacing * 2),
          math.max(18.0, pxH - item.spacing * 2),
        ),
      ),
    );
    if (_editMode) {
      child = AbsorbPointer(child: child);
      child = GestureDetector(
        onTap: () {
          setState(() => _selectedId = item.id);
          _openItemInspector(item);
        },
        onPanUpdate: (d) {
          setState(() {
            _selectedId = item.id;
            item.x = ((item.x * cw + d.delta.dx) / cw).clamp(0.05, 0.95);
            item.y = ((item.y * ch + d.delta.dy) / ch).clamp(0.06, 0.94);
          });
        },
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              width: pxW,
              height: pxH,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: isSelected
                      ? RootMoteTokens.signal
                      : Colors.white.withValues(alpha: 0.45),
                  width: isSelected ? 2 : 1,
                ),
                color: isSelected
                    ? RootMoteTokens.signal.withValues(alpha: 0.08)
                    : Colors.transparent,
              ),
              child: child,
            ),
            if (isSelected)
              Positioned(
                right: -8,
                bottom: -8,
                child: GestureDetector(
                  onPanUpdate: (d) {
                    setState(() {
                      item.w = (item.w + d.delta.dx / cw).clamp(0.04, 0.55);
                      item.h = (item.h + d.delta.dy / ch).clamp(0.05, 0.88);
                    });
                  },
                  child: Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: RootMoteTokens.signal,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.black, width: 1.5),
                    ),
                    child: const Icon(
                      Icons.open_in_full_rounded,
                      size: 13,
                      color: Colors.black,
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    }

    return Positioned(
      left: left,
      top: top,
      width: pxW,
      height: pxH,
      child: child,
    );
  }

  Widget _renderControl(
    GamepadControlItem item,
    bool isPs,
    double pxW,
    double pxH,
  ) {
    final p = widget.profile;
    final accent = Color(item.colorHex);
    final sq = math.min(pxW, pxH);

    switch (item.kind) {
      case 'stickL':
        return Center(
          child: _RealisticThumbstick(
            label: item.label,
            size: sq,
            accent: accent,
            onMove: (x, y) {
              final sx = applyRadialDeadzone(x * p.sensitivity, p.deadzone);
              final sy = applyRadialDeadzone(y * p.sensitivity, p.deadzone);
              _state.lx = (sx * 32767).round();
              _state.ly = (-sy * 32767).round();
              _emit();
            },
          ),
        );
      case 'stickR':
        return Center(
          child: _RealisticThumbstick(
            label: item.label,
            size: sq,
            accent: accent,
            onMove: (x, y) {
              final sx = applyRadialDeadzone(x * p.sensitivity, p.deadzone);
              final sy = applyRadialDeadzone(y * p.sensitivity, p.deadzone);
              _state.rx = (sx * 32767).round();
              _state.ry = (-sy * 32767).round();
              _emit();
            },
          ),
        );
      case 'dpad':
        return Center(
          child: _wrapBtnCfg(
            'D-Pad',
            _UnifiedCrossDPad(size: sq, onButton: _setBtn),
          ),
        );
      case 'cluster':
        return Center(
          child: _AcrylicFaceCluster(
            isPs: isPs,
            size: sq,
            profile: widget.profile,
            editMode: _editMode,
            onButtonCfg: _setBtnCfg,
          ),
        );
      case 'wheel':
        return Center(
          child: Transform.rotate(
            angle: _wheelAngle,
            child: SizedBox(
              width: sq,
              height: sq,
              child: CustomPaint(painter: _SteeringWheelPainter()),
            ),
          ),
        );
      case 'pedal':
        return _MetalPedal(
          label: item.label,
          accent: accent,
          onChanged: (d) => _triggerAction(item.action, d),
        );
      default:
        return _MetalPedal(
          label: item.label,
          accent: accent,
          onChanged: (d) => _triggerAction(item.action, d),
        );
    }
  }

  Future<void> _openItemInspector(GamepadControlItem item) async {
    final labelCtrl = TextEditingController(text: item.label);
    var action = item.action;
    var w = item.w;
    var h = item.h;
    var innerScale = item.innerScale;
    var spacing = item.spacing;

    const actions = [
      ('a', 'Bouton A / Croix (Nitro)'),
      ('b', 'Bouton B / Rond (Drift / Frein à main)'),
      ('x', 'Bouton X / Carré (Tir / Action)'),
      ('y', 'Bouton Y / Triangle (Changer objet)'),
      ('rt', 'Gâchette RT / R2 (Gaz)'),
      ('lt', 'Gâchette LT / L2 (Frein)'),
      ('lb', 'Bumper LB / L1'),
      ('rb', 'Bumper RB / R1'),
      ('rt+b', 'Combo Gaz + Drift (RT + B)'),
      ('a+b', 'Combo A + B'),
      ('lb+rb', 'Combo LB + RB'),
      ('x+y', 'Combo X + Y'),
      ('start', 'Menu / Start'),
      ('back', 'View / Back'),
      ('guide', 'Home / Guide'),
      ('stickL', 'Stick Gauche'),
      ('stickR', 'Stick Droit'),
      ('dpad', 'Croix directionnelle (D-Pad)'),
      ('cluster', 'Bloc A B X Y'),
      ('wheel', 'Volant Gyroscopique'),
    ];

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: RootMoteTokens.surfaceOf(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setM) => Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            16,
            20,
            MediaQuery.of(ctx).viewInsets.bottom + 20,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Configurer "${item.label}"',
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.copy_rounded),
                          tooltip: 'Dupliquer',
                          onPressed: () {
                            final clone = GamepadControlItem(
                              id: 'dup_${DateTime.now().microsecondsSinceEpoch}',
                              kind: item.kind,
                              label: item.label,
                              action: item.action,
                              x: (item.x + 0.08).clamp(0.05, 0.95),
                              y: (item.y + 0.08).clamp(0.06, 0.94),
                              w: item.w,
                              h: item.h,
                              colorHex: item.colorHex,
                            );
                            setState(() {
                              _items.add(clone);
                              _selectedId = clone.id;
                            });
                            Navigator.pop(ctx);
                          },
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline_rounded, color: RootMoteTokens.danger),
                          tooltip: 'Supprimer cette touche',
                          onPressed: () {
                            setState(() {
                              _items.removeWhere((e) => e.id == item.id);
                              _selectedId = null;
                            });
                            Navigator.pop(ctx);
                          },
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: labelCtrl,
                  decoration: const InputDecoration(labelText: 'Nom affiché sur la touche'),
                  onChanged: (v) => setState(() => item.label = v.trim().isEmpty ? item.label : v.trim()),
                ),
                const SizedBox(height: 10),
                if (item.kind == 'button' || item.kind == 'pedal') ...[
                  InputDecorator(
                    decoration: const InputDecoration(labelText: 'Action Xbox / Jeu'),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        isExpanded: true,
                        isDense: true,
                        value: actions.any((a) => a.$1 == action) ? action : 'a',
                        items: actions
                            .where((a) => !['stickL', 'stickR', 'dpad', 'cluster', 'wheel'].contains(a.$1))
                            .map((a) => DropdownMenuItem(value: a.$1, child: Text(a.$2)))
                            .toList(),
                        onChanged: (v) {
                          if (v == null) return;
                          setM(() => action = v);
                          setState(() => item.action = v);
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                Text('Largeur (${(w * 100).round()}%)', style: const TextStyle(fontSize: 12)),
                Slider(
                  value: w.clamp(0.04, 0.55),
                  min: 0.04,
                  max: 0.55,
                  onChanged: (v) {
                    setM(() => w = v);
                    setState(() => item.w = v);
                  },
                ),
                Text('Hauteur (${(h * 100).round()}%)', style: const TextStyle(fontSize: 12)),
                Slider(
                  value: h.clamp(0.05, 0.88),
                  min: 0.05,
                  max: 0.88,
                  onChanged: (v) {
                    setM(() => h = v);
                    setState(() => item.h = v);
                  },
                ),
                Text('Taille boutons intérieurs (${(innerScale * 100).round()}%)', style: const TextStyle(fontSize: 12)),
                Slider(
                  value: innerScale.clamp(0.5, 1.5),
                  min: 0.5,
                  max: 1.5,
                  onChanged: (v) {
                    setM(() => innerScale = v);
                    setState(() => item.innerScale = v);
                  },
                ),
                Text('Espacement / Marge (${spacing.round()} px)', style: const TextStyle(fontSize: 12)),
                Slider(
                  value: spacing.clamp(0.0, 16.0),
                  min: 0.0,
                  max: 16.0,
                  divisions: 16,
                  onChanged: (v) {
                    setM(() => spacing = v);
                    setState(() => item.spacing = v);
                  },
                ),
                const SizedBox(height: 6),
                const Text('Couleur', style: TextStyle(fontSize: 12)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: [
                    0xFF00E599,
                    0xFF38BDF8,
                    0xFFF87171,
                    0xFFF59E0B,
                    0xFFA855F7,
                    0xFF94A3B8,
                  ].map((hex) {
                    final sel = item.colorHex == hex;
                    return GestureDetector(
                      onTap: () {
                        setM(() {});
                        setState(() => item.colorHex = hex);
                      },
                      child: Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: Color(hex),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: sel ? Colors.white : Colors.transparent,
                            width: 2.5,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Appliquer'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _addNewControlDialog() async {
    final labelCtrl = TextEditingController(text: 'TIR');
    var kind = 'pedal';
    var action = 'x';
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          backgroundColor: RootMoteTokens.surfaceOf(context),
          title: const Text('Ajouter un contrôle'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: labelCtrl,
                decoration: const InputDecoration(labelText: 'Nom (ex: TIR, NITRO, LB...)'),
              ),
              const SizedBox(height: 10),
              InputDecorator(
                decoration: const InputDecoration(labelText: 'Type'),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    isExpanded: true,
                    isDense: true,
                    value: kind,
                    items: const [
                      DropdownMenuItem(value: 'pedal', child: Text('Bouton / Pédale')),
                      DropdownMenuItem(value: 'stickL', child: Text('Stick Gauche')),
                      DropdownMenuItem(value: 'stickR', child: Text('Stick Droit')),
                      DropdownMenuItem(value: 'dpad', child: Text('D-Pad')),
                      DropdownMenuItem(value: 'cluster', child: Text('Bloc ABXY')),
                    ],
                    onChanged: (v) {
                      if (v == null) return;
                      setD(() => kind = v);
                    },
                  ),
                ),
              ),
              if (kind == 'pedal') ...[
                const SizedBox(height: 10),
                InputDecorator(
                  decoration: const InputDecoration(labelText: 'Action'),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      isExpanded: true,
                      isDense: true,
                      value: action,
                      items: const [
                        DropdownMenuItem(value: 'a', child: Text('A (Nitro)')),
                        DropdownMenuItem(value: 'b', child: Text('B (Drift)')),
                        DropdownMenuItem(value: 'x', child: Text('X (Tir)')),
                        DropdownMenuItem(value: 'y', child: Text('Y (Objet)')),
                        DropdownMenuItem(value: 'rt', child: Text('RT (Gaz)')),
                        DropdownMenuItem(value: 'lt', child: Text('LT (Frein)')),
                        DropdownMenuItem(value: 'lb', child: Text('LB')),
                        DropdownMenuItem(value: 'rb', child: Text('RB')),
                        DropdownMenuItem(value: 'start', child: Text('Start / Menu')),
                      ],
                      onChanged: (v) {
                        if (v != null) setD(() => action = v);
                      },
                    ),
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
            FilledButton(
              onPressed: () {
                final id = 'custom_${DateTime.now().microsecondsSinceEpoch}';
                setState(() {
                  _items.add(
                    GamepadControlItem(
                      id: id,
                      kind: kind,
                      label: labelCtrl.text.trim().isEmpty ? 'BTN' : labelCtrl.text.trim(),
                      action: kind == 'pedal' ? action : kind,
                      x: 0.5,
                      y: 0.5,
                      w: kind == 'pedal' ? 0.16 : 0.22,
                      h: kind == 'pedal' ? 0.22 : 0.44,
                      colorHex: widget.playerColor.toARGB32(),
                    ),
                  );
                  _selectedId = id;
                });
                Navigator.pop(ctx);
              },
              child: const Text('Ajouter'),
            ),
          ],
        ),
      ),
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
  final GamepadProfile profile;
  final bool editMode;
  final void Function(String id, int mask, bool pressed) onButtonCfg;
  const _AcrylicFaceCluster({
    required this.isPs,
    required this.size,
    required this.profile,
    required this.editMode,
    required this.onButtonCfg,
  });

  Widget _apply(String id, Widget child) {
    final cfg = profile.buttonConfigFor(id);
    if (!cfg.visible && !editMode) return const SizedBox.shrink();
    Widget out = child;
    if (cfg.scale != 1.0) {
      out = Transform.scale(scale: cfg.scale.clamp(0.6, 1.6), child: out);
    }
    if (cfg.opacity < 1.0) {
      out = Opacity(opacity: cfg.opacity.clamp(0.2, 1.0), child: out);
    }
    return out;
  }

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
            child: _apply(
              'Y',
              _AcrylicBtn(
                btnSize,
                isPs ? '△' : 'Y',
                isPs ? const Color(0xFF10B981) : const Color(0xFFFBBF24),
                (d) => onButtonCfg('Y', GamepadBtn.y, d),
              ),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: _apply(
              'A',
              _AcrylicBtn(
                btnSize,
                isPs ? '✕' : 'A',
                isPs ? const Color(0xFF60A5FA) : const Color(0xFF22C55E),
                (d) => onButtonCfg('A', GamepadBtn.a, d),
              ),
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: _apply(
              'X',
              _AcrylicBtn(
                btnSize,
                isPs ? '□' : 'X',
                isPs ? const Color(0xFFF472B6) : const Color(0xFF3B82F6),
                (d) => onButtonCfg('X', GamepadBtn.x, d),
              ),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: _apply(
              'B',
              _AcrylicBtn(
                btnSize,
                isPs ? '○' : 'B',
                const Color(0xFFEF4444),
                (d) => onButtonCfg('B', GamepadBtn.b, d),
              ),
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
