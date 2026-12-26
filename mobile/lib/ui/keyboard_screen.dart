import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/client.dart';
import '../core/protocol.dart';
import '../core/theme.dart';

enum _KbTab { direct, pcPad, macros }

enum _MacroType { keyCombo, text }

class _KeyOption {
  final String label;
  final int vk;
  const _KeyOption(this.label, this.vk);
}

const List<_KeyOption> _kMainKeys = [
  _KeyOption('Aucune (modificateurs seuls)', 0),
  _KeyOption('Capture (PrtScr)', 0x2C),
  _KeyOption('Entrée', 0x0D),
  _KeyOption('Échap (Esc)', 0x1B),
  _KeyOption('Tab', 0x09),
  _KeyOption('Espace', 0x20),
  _KeyOption('Suppr (Del)', 0x2E),
  _KeyOption('Retour (Backspace)', 0x08),
  _KeyOption('Flèche Haut', 0x26),
  _KeyOption('Flèche Bas', 0x28),
  _KeyOption('Flèche Gauche', 0x25),
  _KeyOption('Flèche Droite', 0x27),
  _KeyOption('A', 0x41),
  _KeyOption('B', 0x42),
  _KeyOption('C', 0x43),
  _KeyOption('D', 0x44),
  _KeyOption('E', 0x45),
  _KeyOption('F', 0x46),
  _KeyOption('G', 0x47),
  _KeyOption('H', 0x48),
  _KeyOption('I', 0x49),
  _KeyOption('J', 0x4A),
  _KeyOption('K', 0x4B),
  _KeyOption('L', 0x4C),
  _KeyOption('M', 0x4D),
  _KeyOption('N', 0x4E),
  _KeyOption('O', 0x4F),
  _KeyOption('P', 0x50),
  _KeyOption('Q', 0x51),
  _KeyOption('R', 0x52),
  _KeyOption('S', 0x53),
  _KeyOption('T', 0x54),
  _KeyOption('U', 0x55),
  _KeyOption('V', 0x56),
  _KeyOption('W', 0x57),
  _KeyOption('X', 0x58),
  _KeyOption('Y', 0x59),
  _KeyOption('Z', 0x5A),
  _KeyOption('F1', 0x70),
  _KeyOption('F2', 0x71),
  _KeyOption('F3', 0x72),
  _KeyOption('F4', 0x73),
  _KeyOption('F5', 0x74),
  _KeyOption('F6', 0x75),
  _KeyOption('F7', 0x76),
  _KeyOption('F8', 0x77),
  _KeyOption('F9', 0x78),
  _KeyOption('F10', 0x79),
  _KeyOption('F11', 0x7A),
  _KeyOption('F12', 0x7B),
];

class _UserMacro {
  String label;
  String? text;
  List<int>? keys;
  _UserMacro({required this.label, this.text, this.keys});

  String get summary {
    if (text != null) return text!;
    if (keys == null || keys!.isEmpty) return '';
    return keys!.map(_vkName).join(' + ');
  }

  static String _vkName(int vk) {
    switch (vk) {
      case 0x11:
        return 'Ctrl';
      case 0x12:
        return 'Alt';
      case 0x10:
        return 'Shift';
      case 0x5B:
        return 'Win';
      default:
        for (final k in _kMainKeys) {
          if (k.vk == vk) return k.label;
        }
        return '0x${vk.toRadixString(16).toUpperCase()}';
    }
  }
}

class KeyboardScreen extends StatefulWidget {
  final RootMoteClient client;
  const KeyboardScreen({super.key, required this.client});

  @override
  State<KeyboardScreen> createState() => _KeyboardScreenState();
}

class _KeyboardScreenState extends State<KeyboardScreen> {
  static const String _sentinel = '\u200B';

  _KbTab _tab = _KbTab.direct;
  final _liveCtrl = TextEditingController(text: _sentinel);
  final _liveFocus = FocusNode();
  bool _updatingLive = false;
  String _lastSent = '';

  bool _ctrl = false;
  bool _alt = false;
  bool _shift = false;
  bool _win = false;

  final List<_UserMacro> _macros = [
    _UserMacro(label: 'Capture zone', keys: [0x5B, 0x10, 0x53]),
    _UserMacro(label: 'Capture écran complet', keys: [0x2C]),
    _UserMacro(label: 'Tout sélectionner', keys: [0x11, 0x41]),
    _UserMacro(label: 'Copier', keys: [0x11, 0x43]),
    _UserMacro(label: 'Coller', keys: [0x11, 0x56]),
    _UserMacro(label: 'Verrouiller PC', keys: [0x5B, 0x4C]),
  ];

  @override
  void initState() {
    super.initState();
    _liveCtrl.selection = const TextSelection.collapsed(offset: 1);
  }

  @override
  void dispose() {
    _liveCtrl.dispose();
    _liveFocus.dispose();
    super.dispose();
  }

  void _onLiveChanged(String value) {
    if (_updatingLive) return;
    _updatingLive = true;

    if (value.isEmpty) {
      widget.client.sendKeyTap(0x08);
      setState(() => _lastSent = '⌫');
    } else {
      final clean = value.replaceAll(_sentinel, '');
      if (clean.isNotEmpty) {
        widget.client.sendText(clean);
        setState(() => _lastSent = clean);
      }
    }

    _liveCtrl.value = const TextEditingValue(
      text: _sentinel,
      selection: TextSelection.collapsed(offset: 1),
    );
    _updatingLive = false;
  }

  void _toggleMod(int vk, bool current, ValueChanged<bool> setter) {
    final next = !current;
    setter(next);
    widget.client.sendKeyEvent(vk, next);
    HapticFeedback.selectionClick();
  }

  void _sendCombo(List<int> vks) {
    for (final k in vks) {
      widget.client.sendKeyEvent(k, true);
    }
    for (final k in vks.reversed) {
      widget.client.sendKeyEvent(k, false);
    }
    HapticFeedback.lightImpact();
  }

  Future<void> _openPasteDialog() async {
    final ctrl = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Envoyer un bloc de texte'),
        content: TextField(
          controller: ctrl,
          maxLines: 3,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'Collez ou tapez votre texte ici...',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('Envoyer au PC'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (text != null && text.isNotEmpty) {
      widget.client.sendText(text);
    }
  }

  Future<void> _openFunctionKeysSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: RootMoteTokens.surfaceOf(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Touches de fonction (F1 – F12)',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: List.generate(
                12,
                (i) => ActionChip(
                  label: Text('F${i + 1}'),
                  onPressed: () {
                    HapticFeedback.lightImpact();
                    widget.client.sendKeyTap(0x70 + i);
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Interactive Shortcut Builder: pick Ctrl/Alt/Shift/Win + any key OR text!
  Future<void> _openMacroEditor({_UserMacro? existing}) async {
    var type = existing?.text != null ? _MacroType.text : _MacroType.keyCombo;
    final nameCtrl = TextEditingController(text: existing?.label ?? '');
    final textCtrl = TextEditingController(text: existing?.text ?? '');

    var useCtrl = existing?.keys?.contains(0x11) ?? false;
    var useAlt = existing?.keys?.contains(0x12) ?? false;
    var useShift = existing?.keys?.contains(0x10) ?? false;
    var useWin = existing?.keys?.contains(0x5B) ?? false;

    int mainVk = 0x53; // Default 'S'
    if (existing?.keys != null) {
      final nonMod = existing!.keys!
          .where((k) => k != 0x11 && k != 0x12 && k != 0x10 && k != 0x5B)
          .toList();
      mainVk = nonMod.isNotEmpty ? nonMod.first : 0;
    }

    List<int> buildKeys() {
      final list = <int>[];
      if (useCtrl) list.add(0x11);
      if (useAlt) list.add(0x12);
      if (useShift) list.add(0x10);
      if (useWin) list.add(0x5B);
      if (mainVk != 0) list.add(mainVk);
      return list;
    }

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: RootMoteTokens.surfaceOf(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) {
          final previewKeys = buildKeys();
          final previewText = previewKeys.map(_UserMacro._vkName).join(' + ');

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
                  Text(
                    existing == null
                        ? 'Créer un raccourci'
                        : 'Modifier le raccourci',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<_MacroType>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(
                          value: _MacroType.keyCombo,
                          icon: Icon(
                            Icons.keyboard_command_key_rounded,
                            size: 16,
                          ),
                          label: Text('Combinaison touches'),
                        ),
                        ButtonSegment(
                          value: _MacroType.text,
                          icon: Icon(Icons.notes_rounded, size: 16),
                          label: Text('Texte'),
                        ),
                      ],
                      selected: {type},
                      onSelectionChanged: (s) => setModal(() => type = s.first),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Nom du bouton (optionnel)',
                      hintText: 'Ex: Capture écran, Fermer, Terminal...',
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (type == _MacroType.keyCombo) ...[
                    Text(
                      '1. Choisissez les touches de contrôle',
                      style: TextStyle(
                        fontSize: 12,
                        color: RootMoteTokens.textSecondaryOf(context),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilterChip(
                          label: const Text('Ctrl'),
                          selected: useCtrl,
                          onSelected: (v) => setModal(() => useCtrl = v),
                        ),
                        FilterChip(
                          label: const Text('Alt'),
                          selected: useAlt,
                          onSelected: (v) => setModal(() => useAlt = v),
                        ),
                        FilterChip(
                          label: const Text('Shift'),
                          selected: useShift,
                          onSelected: (v) => setModal(() => useShift = v),
                        ),
                        FilterChip(
                          label: const Text('Win / Super'),
                          selected: useWin,
                          onSelected: (v) => setModal(() => useWin = v),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      '2. Choisissez la touche principale',
                      style: TextStyle(
                        fontSize: 12,
                        color: RootMoteTokens.textSecondaryOf(context),
                      ),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<int>(
                      value: _kMainKeys.any((k) => k.vk == mainVk) ? mainVk : 0,
                      dropdownColor: RootMoteTokens.surfaceRaisedOf(context),
                      items: _kMainKeys
                          .map(
                            (k) => DropdownMenuItem<int>(
                              value: k.vk,
                              child: Text(k.label),
                            ),
                          )
                          .toList(),
                      onChanged: (v) => setModal(() => mainVk = v ?? 0),
                    ),
                    const SizedBox(height: 14),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: RootMoteTokens.bgOf(context),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: RootMoteTokens.borderOf(context)),
                      ),
                      child: Text(
                        previewText.isEmpty
                            ? 'Sélectionnez au moins une touche'
                            : 'Aperçu : $previewText',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: RootMoteTokens.signalOf(context),
                        ),
                      ),
                    ),
                  ] else ...[
                    TextField(
                      controller: textCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Texte à envoyer au PC',
                        hintText: 'Ex: sudo apt update',
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () {
                        if (type == _MacroType.keyCombo && previewKeys.isEmpty)
                          return;
                        if (type == _MacroType.text && textCtrl.text.isEmpty)
                          return;
                        Navigator.pop(ctx, true);
                      },
                      child: const Text('Enregistrer le raccourci'),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );

    if (saved == true && mounted) {
      final keys = buildKeys();
      final autoName = type == _MacroType.keyCombo
          ? keys.map(_UserMacro._vkName).join(' + ')
          : textCtrl.text.trim();
      final finalName = nameCtrl.text.trim().isEmpty
          ? autoName
          : nameCtrl.text.trim();

      setState(() {
        if (existing != null) {
          existing.label = finalName;
          existing.keys = type == _MacroType.keyCombo ? keys : null;
          existing.text = type == _MacroType.text ? textCtrl.text : null;
        } else {
          _macros.add(
            _UserMacro(
              label: finalName,
              keys: type == _MacroType.keyCombo ? keys : null,
              text: type == _MacroType.text ? textCtrl.text : null,
            ),
          );
        }
      });
    }
    nameCtrl.dispose();
    textCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: SegmentedButton<_KbTab>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: _KbTab.direct, label: Text('Direct')),
                    ButtonSegment(value: _KbTab.pcPad, label: Text('Pavé PC')),
                    ButtonSegment(value: _KbTab.macros, label: Text('Macros')),
                  ],
                  selected: {_tab},
                  onSelectionChanged: (s) => setState(() => _tab = s.first),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                tooltip: 'Clavier Paysage + Souris',
                icon: const Icon(Icons.screen_rotation_rounded),
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => _KeyboardLandscapePage(client: widget.client),
                    ),
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: switch (_tab) {
              _KbTab.direct => _buildDirectView(),
              _KbTab.pcPad => _buildPcPadView(),
              _KbTab.macros => _buildMacrosView(),
            },
          ),
        ],
      ),
    );
  }

  Widget _buildDirectView() {
    return ListView(
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: RootMoteTokens.surfaceOf(context),
            borderRadius: BorderRadius.circular(RootMoteTokens.radiusSurface),
            border: Border.all(color: RootMoteTokens.borderOf(context)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Clavier du téléphone en direct',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Text(
                'Utilisez Gboard ou Samsung Keyboard : chaque touche est tapée instantanément sur le PC.',
                style: TextStyle(
                  fontSize: 13,
                  color: RootMoteTokens.textSecondaryOf(context),
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _liveCtrl,
                focusNode: _liveFocus,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  hintText: 'Touchez ici pour écrire...',
                  suffixIcon: IconButton(
                    tooltip: 'Entrée',
                    icon: const Icon(Icons.keyboard_return_rounded),
                    onPressed: () => widget.client.sendKeyTap(0x0D),
                  ),
                ),
                onChanged: _onLiveChanged,
                onSubmitted: (_) {
                  widget.client.sendKeyTap(0x0D);
                  _liveFocus.requestFocus();
                },
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => _liveFocus.requestFocus(),
                      icon: const Icon(Icons.keyboard_rounded, size: 18),
                      label: const Text('Ouvrir le clavier'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 46),
                      side: BorderSide(color: RootMoteTokens.borderOf(context)),
                    ),
                    onPressed: _openPasteDialog,
                    icon: const Icon(Icons.paste_rounded, size: 18),
                    label: const Text('Coller'),
                  ),
                ],
              ),
              if (_lastSent.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  'Dernière frappe : $_lastSent',
                  style: TextStyle(
                    fontSize: 12,
                    color: RootMoteTokens.signalOf(context),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 18),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          alignment: WrapAlignment.center,
          children: [
            _SimpleKeyBtn('Esc', () => widget.client.sendKeyTap(0x1B)),
            _SimpleKeyBtn('Tab', () => widget.client.sendKeyTap(0x09)),
            _SimpleKeyBtn('Retour', () => widget.client.sendKeyTap(0x08)),
            _SimpleKeyBtn('Suppr', () => widget.client.sendKeyTap(0x2E)),
            _SimpleKeyBtn('Entrée', () => widget.client.sendKeyTap(0x0D)),
          ],
        ),
      ],
    );
  }

  Widget _buildPcPadView() {
    return ListView(
      children: [
        // Quick System Tools: Screenshot, Select All, Copy/Cut/Paste
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: RootMoteTokens.surfaceOf(context),
            borderRadius: BorderRadius.circular(RootMoteTokens.radiusSurface),
            border: Border.all(color: RootMoteTokens.borderOf(context)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Outils rapides',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ActionChip(
                    avatar: const Icon(
                      Icons.screenshot_monitor_rounded,
                      size: 16,
                    ),
                    label: const Text('Capture écran'),
                    onPressed: () => _sendCombo([0x2C]),
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.crop_rounded, size: 16),
                    label: const Text('Capture zone'),
                    onPressed: () => _sendCombo([0x5B, 0x10, 0x53]),
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.select_all_rounded, size: 16),
                    label: const Text('Tout sélect.'),
                    onPressed: () => _sendCombo([0x11, 0x41]),
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.copy_rounded, size: 16),
                    label: const Text('Copier'),
                    onPressed: () => _sendCombo([0x11, 0x43]),
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.content_cut_rounded, size: 16),
                    label: const Text('Couper'),
                    onPressed: () => _sendCombo([0x11, 0x58]),
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.paste_rounded, size: 16),
                    label: const Text('Coller'),
                    onPressed: () => _sendCombo([0x11, 0x56]),
                  ),
                ],
              ),
            ],
          ),
        ),

        const SizedBox(height: 14),

        // Sticky Modifiers + F1-F12 drawer
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: RootMoteTokens.surfaceOf(context),
            borderRadius: BorderRadius.circular(RootMoteTokens.radiusSurface),
            border: Border.all(color: RootMoteTokens.borderOf(context)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Modificateurs',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: _openFunctionKeysSheet,
                    child: const Text('F1 – F12'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilterChip(
                    label: const Text('Ctrl'),
                    selected: _ctrl,
                    onSelected: (_) => _toggleMod(
                      0x11,
                      _ctrl,
                      (v) => setState(() => _ctrl = v),
                    ),
                  ),
                  FilterChip(
                    label: const Text('Alt'),
                    selected: _alt,
                    onSelected: (_) =>
                        _toggleMod(0x12, _alt, (v) => setState(() => _alt = v)),
                  ),
                  FilterChip(
                    label: const Text('Shift'),
                    selected: _shift,
                    onSelected: (_) => _toggleMod(
                      0x10,
                      _shift,
                      (v) => setState(() => _shift = v),
                    ),
                  ),
                  FilterChip(
                    label: const Text('Win / Super'),
                    selected: _win,
                    onSelected: (_) =>
                        _toggleMod(0x5B, _win, (v) => setState(() => _win = v)),
                  ),
                ],
              ),
            ],
          ),
        ),

        const SizedBox(height: 14),

        // Navigation Arrows
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: RootMoteTokens.surfaceOf(context),
            borderRadius: BorderRadius.circular(RootMoteTokens.radiusSurface),
            border: Border.all(color: RootMoteTokens.borderOf(context)),
          ),
          child: Column(
            children: [
              _ArrowBtn(
                Icons.keyboard_arrow_up_rounded,
                () => widget.client.sendKeyTap(0x26),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _ArrowBtn(
                    Icons.keyboard_arrow_left_rounded,
                    () => widget.client.sendKeyTap(0x25),
                  ),
                  const SizedBox(width: 10),
                  _ArrowBtn(
                    Icons.keyboard_arrow_down_rounded,
                    () => widget.client.sendKeyTap(0x28),
                  ),
                  const SizedBox(width: 10),
                  _ArrowBtn(
                    Icons.keyboard_arrow_right_rounded,
                    () => widget.client.sendKeyTap(0x27),
                  ),
                ],
              ),
            ],
          ),
        ),

        const SizedBox(height: 14),

        // Media & Volume
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: RootMoteTokens.surfaceOf(context),
            borderRadius: BorderRadius.circular(RootMoteTokens.radiusSurface),
            border: Border.all(color: RootMoteTokens.borderOf(context)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _ArrowBtn(
                Icons.volume_down_rounded,
                () => widget.client.sendKeyTap(0xAE),
              ),
              _ArrowBtn(
                Icons.volume_off_rounded,
                () => widget.client.sendKeyTap(0xAD),
              ),
              _ArrowBtn(
                Icons.volume_up_rounded,
                () => widget.client.sendKeyTap(0xAF),
              ),
              _ArrowBtn(
                Icons.skip_previous_rounded,
                () => widget.client.sendKeyTap(0xB1),
              ),
              _ArrowBtn(
                Icons.play_arrow_rounded,
                () => widget.client.sendKeyTap(0xB3),
              ),
              _ArrowBtn(
                Icons.skip_next_rounded,
                () => widget.client.sendKeyTap(0xB0),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMacrosView() {
    return Column(
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Vos raccourcis & macros',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
            ),
            FilledButton.tonalIcon(
              onPressed: () => _openMacroEditor(),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('Créer'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Expanded(
          child: ListView.separated(
            itemCount: _macros.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (ctx, i) {
              final m = _macros[i];
              return Container(
                decoration: BoxDecoration(
                  color: RootMoteTokens.surfaceOf(context),
                  borderRadius: BorderRadius.circular(
                    RootMoteTokens.radiusControl,
                  ),
                  border: Border.all(color: RootMoteTokens.borderOf(context)),
                ),
                child: ListTile(
                  leading: Icon(
                    m.keys != null
                        ? Icons.keyboard_command_key_rounded
                        : Icons.bolt_rounded,
                    color: RootMoteTokens.signalOf(context),
                  ),
                  title: Text(
                    m.label,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  subtitle: Text(
                    m.summary,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: RootMoteTokens.textSecondaryOf(context),
                    ),
                  ),
                  onTap: () {
                    HapticFeedback.lightImpact();
                    if (m.keys != null) {
                      _sendCombo(m.keys!);
                    } else if (m.text != null) {
                      widget.client.sendText(m.text!);
                    }
                  },
                  trailing: PopupMenuButton<String>(
                    onSelected: (action) {
                      if (action == 'edit') {
                        _openMacroEditor(existing: m);
                      } else if (action == 'delete') {
                        setState(() => _macros.removeAt(i));
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'edit', child: Text('Modifier')),
                      PopupMenuItem(value: 'delete', child: Text('Supprimer')),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _SimpleKeyBtn extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _SimpleKeyBtn(this.label, this.onTap);

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      style: OutlinedButton.styleFrom(
        side: BorderSide(color: RootMoteTokens.borderOf(context)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      onPressed: () {
        HapticFeedback.lightImpact();
        onTap();
      },
      child: Text(label),
    );
  }
}

class _ArrowBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  const _ArrowBtn(this.icon, this.onTap);

  @override
  Widget build(BuildContext context) {
    return IconButton.filledTonal(
      iconSize: 24,
      icon: Icon(icon),
      onPressed: () {
        HapticFeedback.lightImpact();
        onTap();
      },
    );
  }
}

/// Fullscreen Landscape Keyboard + Mouse Trackpad (Left/Right Click)
class _KeyboardLandscapePage extends StatefulWidget {
  final RootMoteClient client;
  const _KeyboardLandscapePage({required this.client});

  @override
  State<_KeyboardLandscapePage> createState() => _KeyboardLandscapePageState();
}

class _KeyboardLandscapePageState extends State<_KeyboardLandscapePage> {
  bool _ctrl = false;
  bool _alt = false;
  bool _shift = false;
  bool _azerty = true;

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    super.dispose();
  }

  void _tapKey(int vk) {
    HapticFeedback.lightImpact();
    if (_ctrl) widget.client.sendKeyEvent(0x11, true);
    if (_alt) widget.client.sendKeyEvent(0x12, true);
    if (_shift) widget.client.sendKeyEvent(0x10, true);
    widget.client.sendKeyTap(vk);
    if (_shift) widget.client.sendKeyEvent(0x10, false);
    if (_alt) widget.client.sendKeyEvent(0x12, false);
    if (_ctrl) widget.client.sendKeyEvent(0x11, false);
    if (_ctrl || _alt || _shift) {
      setState(() {
        _ctrl = false;
        _alt = false;
        _shift = false;
      });
    }
  }

  Widget _k(String label, int vk, {int flex = 1, bool active = false, VoidCallback? onCustom}) {
    return Expanded(
      flex: flex,
      child: Padding(
        padding: const EdgeInsets.all(2.5),
        child: Material(
          color: active
              ? RootMoteTokens.signalOf(context)
              : RootMoteTokens.surfaceRaisedOf(context),
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: onCustom ?? () => _tapKey(vk),
            child: Container(
              alignment: Alignment.center,
              height: double.infinity,
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: active
                      ? const Color(0xFF042419)
                      : RootMoteTokens.textPrimaryOf(context),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final r2 = _azerty
        ? [('A', 0x41), ('Z', 0x5A), ('E', 0x45), ('R', 0x52), ('T', 0x54), ('Y', 0x59), ('U', 0x55), ('I', 0x49), ('O', 0x4F), ('P', 0x50)]
        : [('Q', 0x51), ('W', 0x57), ('E', 0x45), ('R', 0x52), ('T', 0x54), ('Y', 0x59), ('U', 0x55), ('I', 0x49), ('O', 0x4F), ('P', 0x50)];
    final r3 = _azerty
        ? [('Q', 0x51), ('S', 0x53), ('D', 0x44), ('F', 0x46), ('G', 0x47), ('H', 0x48), ('J', 0x4A), ('K', 0x4B), ('L', 0x4C), ('M', 0x4D)]
        : [('A', 0x41), ('S', 0x53), ('D', 0x44), ('F', 0x46), ('G', 0x47), ('H', 0x48), ('J', 0x4A), ('K', 0x4B), ('L', 0x4C)];
    final r4 = _azerty
        ? [('W', 0x57), ('X', 0x58), ('C', 0x43), ('V', 0x56), ('B', 0x42), ('N', 0x4E)]
        : [('Z', 0x5A), ('X', 0x58), ('C', 0x43), ('V', 0x56), ('B', 0x42), ('N', 0x4E), ('M', 0x4D)];

    return Scaffold(
      backgroundColor: RootMoteTokens.bgOf(context),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: [
              // Left: Large Landscape Keyboard
              Expanded(
                flex: 13,
                child: Column(
                  children: [
                    Row(
                      children: [
                        TextButton.icon(
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(Icons.close_rounded, size: 16),
                          label: const Text('Quitter', style: TextStyle(fontSize: 12)),
                        ),
                        const Spacer(),
                        ChoiceChip(
                          label: Text(_azerty ? 'AZERTY' : 'QWERTY', style: const TextStyle(fontSize: 11)),
                          selected: true,
                          onSelected: (_) => setState(() => _azerty = !_azerty),
                        ),
                      ],
                    ),
                    Expanded(
                      child: Row(
                        children: [
                          _k('ESC', 0x1B),
                          for (var i = 1; i <= 9; i++) _k('$i', 0x30 + i),
                          _k('0', 0x30),
                          _k('⌫', 0x08, flex: 2),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Row(
                        children: [
                          _k('TAB', 0x09),
                          for (final k in r2) _k(k.$1, k.$2),
                          _k('⏎', 0x0D, flex: 2),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Row(
                        children: [
                          _k('SHIFT', 0x10, flex: 2, active: _shift, onCustom: () => setState(() => _shift = !_shift)),
                          for (final k in r3) _k(k.$1, k.$2),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Row(
                        children: [
                          _k('CTRL', 0x11, active: _ctrl, onCustom: () => setState(() => _ctrl = !_ctrl)),
                          _k('ALT', 0x12, active: _alt, onCustom: () => setState(() => _alt = !_alt)),
                          _k('WIN', 0x5B),
                          for (final k in r4) _k(k.$1, k.$2),
                          _k('ESPACE', 0x20, flex: 3),
                          _k('←', 0x25),
                          _k('↑', 0x26),
                          _k('↓', 0x28),
                          _k('→', 0x27),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              // Right: Mouse Trackpad + Left/Right Click
              Expanded(
                flex: 6,
                child: Column(
                  children: [
                    Expanded(
                      child: GestureDetector(
                        onTap: () {
                          widget.client.sendMouseButton(MouseBtn.left, true);
                          widget.client.sendMouseButton(MouseBtn.left, false);
                        },
                        onDoubleTap: () {
                          widget.client.sendMouseButton(MouseBtn.left, true);
                          widget.client.sendMouseButton(MouseBtn.left, false);
                          widget.client.sendMouseButton(MouseBtn.left, true);
                          widget.client.sendMouseButton(MouseBtn.left, false);
                        },
                        onPanUpdate: (d) {
                          widget.client.sendMouseMove(
                            (d.delta.dx * 2.1).round(),
                            (d.delta.dy * 2.1).round(),
                          );
                        },
                        child: Container(
                          width: double.infinity,
                          decoration: BoxDecoration(
                            color: RootMoteTokens.surfaceOf(context),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: RootMoteTokens.borderOf(context)),
                          ),
                          child: Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.touch_app_rounded, size: 30, color: RootMoteTokens.signalOf(context)),
                                const SizedBox(height: 6),
                                Text(
                                  'Pavé Souris',
                                  style: TextStyle(fontSize: 12, color: RootMoteTokens.textSecondaryOf(context)),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    SizedBox(
                      height: 48,
                      child: Row(
                        children: [
                          Expanded(
                            child: FilledButton.tonal(
                              style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                              onPressed: () {
                                HapticFeedback.lightImpact();
                                widget.client.sendMouseButton(MouseBtn.left, true);
                                widget.client.sendMouseButton(MouseBtn.left, false);
                              },
                              child: const Text('Clic G', style: TextStyle(fontWeight: FontWeight.w700)),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: FilledButton.tonal(
                              style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                              onPressed: () {
                                HapticFeedback.lightImpact();
                                widget.client.sendMouseButton(MouseBtn.right, true);
                                widget.client.sendMouseButton(MouseBtn.right, false);
                              },
                              child: const Text('Clic D', style: TextStyle(fontWeight: FontWeight.w700)),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
