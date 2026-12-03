import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/client.dart';
import '../core/theme.dart';

enum _KeyboardMode { phoneLive, pcShortcuts }

class _CustomMacro {
  final String label;
  final String? text;
  final List<int>? keys;
  const _CustomMacro({required this.label, this.text, this.keys});
}

class KeyboardScreen extends StatefulWidget {
  final RootMoteClient client;
  const KeyboardScreen({super.key, required this.client});

  @override
  State<KeyboardScreen> createState() => _KeyboardScreenState();
}

class _KeyboardScreenState extends State<KeyboardScreen> {
  static const String _sentinel = '\u200B';

  _KeyboardMode _mode = _KeyboardMode.phoneLive;
  final _liveCtrl = TextEditingController(text: _sentinel);
  final _liveFocus = FocusNode();
  final _batchCtrl = TextEditingController();
  bool _updatingLive = false;
  String _lastSentPreview = '';

  bool _ctrl = false;
  bool _alt = false;
  bool _shift = false;
  bool _win = false;

  final List<_CustomMacro> _macros = [
    const _CustomMacro(label: 'Verrouiller PC', keys: [0x5B, 0x4C]),
    const _CustomMacro(label: 'Gestionnaire tâches', keys: [0x11, 0x10, 0x1B]),
    const _CustomMacro(label: 'Nouvel onglet', keys: [0x11, 0x54]),
    const _CustomMacro(label: 'Fermer onglet', keys: [0x11, 0x57]),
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
    _batchCtrl.dispose();
    super.dispose();
  }

  void _onLiveChanged(String value) {
    if (_updatingLive) return;
    _updatingLive = true;

    if (value.isEmpty) {
      // Backspace pressed on Android keyboard
      widget.client.sendKeyTap(0x08);
      setState(() => _lastSentPreview = '⌫ Retour arrière');
    } else {
      final clean = value.replaceAll(_sentinel, '');
      if (clean.isNotEmpty) {
        widget.client.sendText(clean);
        setState(() => _lastSentPreview = clean);
      }
    }

    _liveCtrl.value = const TextEditingValue(
      text: _sentinel,
      selection: TextSelection.collapsed(offset: 1),
    );
    _updatingLive = false;
  }

  void _toggleModifier(int vk, bool current, ValueChanged<bool> setter) {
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

  void _sendBatchText() {
    final txt = _batchCtrl.text;
    if (txt.isEmpty) return;
    widget.client.sendText(txt);
    _batchCtrl.clear();
  }

  Future<void> _addCustomMacroDialog() async {
    final nameCtrl = TextEditingController();
    final textCtrl = TextEditingController();
    final created = await showDialog<_CustomMacro>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nouveau raccourci personnalisé'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(
                labelText: 'Nom du bouton',
                hintText: 'Ex: Mon email, sudo apt...',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: textCtrl,
              decoration: const InputDecoration(
                labelText: 'Texte à taper sur le PC',
                hintText: 'Ex: sudo apt update',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () {
              if (nameCtrl.text.trim().isNotEmpty && textCtrl.text.isNotEmpty) {
                Navigator.pop(
                  ctx,
                  _CustomMacro(label: nameCtrl.text.trim(), text: textCtrl.text),
                );
              }
            },
            child: const Text('Ajouter'),
          ),
        ],
      ),
    );
    nameCtrl.dispose();
    textCtrl.dispose();
    if (created != null && mounted) {
      setState(() => _macros.add(created));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        // Keyboard Mode Selector
        SegmentedButton<_KeyboardMode>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(
              value: _KeyboardMode.phoneLive,
              icon: Icon(Icons.smartphone_rounded, size: 18),
              label: Text('Clavier Téléphone Direct'),
            ),
            ButtonSegment(
              value: _KeyboardMode.pcShortcuts,
              icon: Icon(Icons.keyboard_alt_rounded, size: 18),
              label: Text('Clavier PC & Macros'),
            ),
          ],
          selected: {_mode},
          onSelectionChanged: (s) => setState(() => _mode = s.first),
        ),

        const SizedBox(height: 14),

        if (_mode == _KeyboardMode.phoneLive) ...[
          // Direct Live Phone Keyboard Panel
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: RootMoteTokens.surface,
              borderRadius: BorderRadius.circular(RootMoteTokens.radiusSurface),
              border: Border.all(color: RootMoteTokens.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Frappe en direct (Gboard / Samsung)',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Chaque lettre, accent, espace ou retour arrière tapé sur votre téléphone est envoyé instantanément au PC.',
                  style: TextStyle(fontSize: 12, color: RootMoteTokens.textSecondary),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _liveCtrl,
                  focusNode: _liveFocus,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    hintText: 'Touchez ici pour ouvrir le clavier du téléphone...',
                    suffixIcon: IconButton(
                      tooltip: 'Envoyer Entrée',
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
                const SizedBox(height: 10),
                Row(
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: () => _liveFocus.requestFocus(),
                      icon: const Icon(Icons.keyboard_rounded, size: 18),
                      label: const Text('Ouvrir le clavier'),
                    ),
                    const SizedBox(width: 10),
                    if (_lastSentPreview.isNotEmpty)
                      Expanded(
                        child: Text(
                          'Envoyé : $_lastSentPreview',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: RootMoteTokens.signal,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          // Also allow sending a whole sentence / clipboard block
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _batchCtrl,
                  decoration: const InputDecoration(
                    hintText: 'Ou coller un texte complet à envoyer...',
                    isDense: true,
                  ),
                  onSubmitted: (_) => _sendBatchText(),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _sendBatchText,
                child: const Text('Envoyer'),
              ),
            ],
          ),
        ],

        if (_mode == _KeyboardMode.pcShortcuts) ...[
          // Custom Configurable Macros
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Raccourcis personnalisés',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
              TextButton.icon(
                onPressed: _addCustomMacroDialog,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Configurer'),
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _macros.map((m) {
              return ActionChip(
                avatar: const Icon(Icons.bolt_rounded, size: 16, color: RootMoteTokens.signal),
                label: Text(m.label),
                onPressed: () {
                  HapticFeedback.lightImpact();
                  if (m.keys != null) {
                    _sendCombo(m.keys!);
                  } else if (m.text != null) {
                    widget.client.sendText(m.text!);
                  }
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 14),
        ],

        // Sticky Modifiers (always accessible)
        const Text('Modificateurs (maintien)', style: TextStyle(fontSize: 12, color: RootMoteTokens.textSecondary)),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilterChip(
              label: const Text('Ctrl'),
              selected: _ctrl,
              onSelected: (_) => _toggleModifier(0x11, _ctrl, (v) => setState(() => _ctrl = v)),
            ),
            FilterChip(
              label: const Text('Alt'),
              selected: _alt,
              onSelected: (_) => _toggleModifier(0x12, _alt, (v) => setState(() => _alt = v)),
            ),
            FilterChip(
              label: const Text('Shift'),
              selected: _shift,
              onSelected: (_) => _toggleModifier(0x10, _shift, (v) => setState(() => _shift = v)),
            ),
            FilterChip(
              label: const Text('Win / Super'),
              selected: _win,
              onSelected: (_) => _toggleModifier(0x5B, _win, (v) => setState(() => _win = v)),
            ),
          ],
        ),

        const SizedBox(height: 14),

        // Quick PC Keys
        const Text('Touches système', style: TextStyle(fontSize: 12, color: RootMoteTokens.textSecondary)),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _KeyChip('Esc', () => widget.client.sendKeyTap(0x1B)),
            _KeyChip('Tab', () => widget.client.sendKeyTap(0x09)),
            _KeyChip('Entrée', () => widget.client.sendKeyTap(0x0D)),
            _KeyChip('Retour', () => widget.client.sendKeyTap(0x08)),
            _KeyChip('Suppr', () => widget.client.sendKeyTap(0x2E)),
            _KeyChip('Espace', () => widget.client.sendKeyTap(0x20)),
            _KeyChip('Ctrl+C', () => _sendCombo([0x11, 0x43])),
            _KeyChip('Ctrl+V', () => _sendCombo([0x11, 0x56])),
            _KeyChip('Ctrl+Z', () => _sendCombo([0x11, 0x5A])),
            _KeyChip('Alt+Tab', () => _sendCombo([0x12, 0x09])),
            _KeyChip('Alt+F4', () => _sendCombo([0x12, 0x73])),
            _KeyChip('Win+D', () => _sendCombo([0x5B, 0x44])),
          ],
        ),

        const SizedBox(height: 16),

        // Arrow Keys & Media
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                children: [
                  const Text('Flèches', style: TextStyle(fontSize: 12, color: RootMoteTokens.textSecondary)),
                  const SizedBox(height: 6),
                  _IconKeyBtn(Icons.keyboard_arrow_up_rounded, () => widget.client.sendKeyTap(0x26)),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _IconKeyBtn(Icons.keyboard_arrow_left_rounded, () => widget.client.sendKeyTap(0x25)),
                      const SizedBox(width: 6),
                      _IconKeyBtn(Icons.keyboard_arrow_down_rounded, () => widget.client.sendKeyTap(0x28)),
                      const SizedBox(width: 6),
                      _IconKeyBtn(Icons.keyboard_arrow_right_rounded, () => widget.client.sendKeyTap(0x27)),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: Column(
                children: [
                  const Text('Média & Volume', style: TextStyle(fontSize: 12, color: RootMoteTokens.textSecondary)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    alignment: WrapAlignment.center,
                    children: [
                      _IconKeyBtn(Icons.volume_down_rounded, () => widget.client.sendKeyTap(0xAE)),
                      _IconKeyBtn(Icons.volume_off_rounded, () => widget.client.sendKeyTap(0xAD)),
                      _IconKeyBtn(Icons.volume_up_rounded, () => widget.client.sendKeyTap(0xAF)),
                      _IconKeyBtn(Icons.skip_previous_rounded, () => widget.client.sendKeyTap(0xB1)),
                      _IconKeyBtn(Icons.play_arrow_rounded, () => widget.client.sendKeyTap(0xB3)),
                      _IconKeyBtn(Icons.skip_next_rounded, () => widget.client.sendKeyTap(0xB0)),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),

        const SizedBox(height: 16),

        const Text('Touches de fonction', style: TextStyle(fontSize: 12, color: RootMoteTokens.textSecondary)),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: List.generate(
            12,
            (i) => _KeyChip('F${i + 1}', () => widget.client.sendKeyTap(0x70 + i)),
          ),
        ),
      ],
    );
  }
}

class _KeyChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _KeyChip(this.label, this.onTap);

  @override
  Widget build(BuildContext context) {
    return ActionChip(
      label: Text(label),
      onPressed: () {
        HapticFeedback.lightImpact();
        onTap();
      },
    );
  }
}

class _IconKeyBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  const _IconKeyBtn(this.icon, this.onTap);

  @override
  Widget build(BuildContext context) {
    return IconButton.filledTonal(
      icon: Icon(icon),
      onPressed: () {
        HapticFeedback.lightImpact();
        onTap();
      },
    );
  }
}
