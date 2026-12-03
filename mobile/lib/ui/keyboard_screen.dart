import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/client.dart';
import '../core/theme.dart';

enum _KbTab { direct, pcPad, macros }

class _UserMacro {
  String label;
  String? text;
  List<int>? keys;
  _UserMacro({required this.label, this.text, this.keys});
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
    _UserMacro(label: 'Copier (Ctrl+C)', keys: [0x11, 0x43]),
    _UserMacro(label: 'Coller (Ctrl+V)', keys: [0x11, 0x56]),
    _UserMacro(label: 'Annuler (Ctrl+Z)', keys: [0x11, 0x5A]),
    _UserMacro(label: 'Changer fenêtre (Alt+Tab)', keys: [0x12, 0x09]),
    _UserMacro(label: 'Bureau (Win+D)', keys: [0x5B, 0x44]),
    _UserMacro(label: 'Verrouiller PC (Win+L)', keys: [0x5B, 0x4C]),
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
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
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
      backgroundColor: RootMoteTokens.surface,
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

  Future<void> _openMacroEditor({_UserMacro? existing}) async {
    final nameCtrl = TextEditingController(text: existing?.label ?? '');
    final textCtrl = TextEditingController(text: existing?.text ?? '');

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(existing == null ? 'Créer un raccourci' : 'Modifier le raccourci'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(
                labelText: 'Nom du raccourci',
                hintText: 'Ex: Mon email, Commande terminal...',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: textCtrl,
              decoration: const InputDecoration(
                labelText: 'Texte envoyé au PC',
                hintText: 'Ex: sudo apt update',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(
            onPressed: () {
              if (nameCtrl.text.trim().isNotEmpty && textCtrl.text.isNotEmpty) {
                Navigator.pop(ctx, true);
              }
            },
            child: const Text('Enregistrer'),
          ),
        ],
      ),
    );

    if (saved == true && mounted) {
      setState(() {
        if (existing != null) {
          existing.label = nameCtrl.text.trim();
          existing.text = textCtrl.text;
          existing.keys = null;
        } else {
          _macros.add(_UserMacro(label: nameCtrl.text.trim(), text: textCtrl.text));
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
          // Clean 3-tab selector (never dumps everything on one screen)
          SegmentedButton<_KbTab>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: _KbTab.direct, label: Text('Direct')),
              ButtonSegment(value: _KbTab.pcPad, label: Text('Pavé PC')),
              ButtonSegment(value: _KbTab.macros, label: Text('Macros')),
            ],
            selected: {_tab},
            onSelectionChanged: (s) => setState(() => _tab = s.first),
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
            color: RootMoteTokens.surface,
            borderRadius: BorderRadius.circular(RootMoteTokens.radiusSurface),
            border: Border.all(color: RootMoteTokens.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Clavier du téléphone en direct',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              const Text(
                'Utilisez Gboard ou Samsung Keyboard : chaque touche est tapée instantanément sur le PC.',
                style: TextStyle(fontSize: 13, color: RootMoteTokens.textSecondary, height: 1.4),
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
                      side: const BorderSide(color: RootMoteTokens.border),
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
                  style: const TextStyle(fontSize: 12, color: RootMoteTokens.signal),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 18),
        // Only the 5 essential companion keys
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
        // Sticky Modifiers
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
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Modificateurs',
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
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
                    onSelected: (_) => _toggleMod(0x11, _ctrl, (v) => setState(() => _ctrl = v)),
                  ),
                  FilterChip(
                    label: const Text('Alt'),
                    selected: _alt,
                    onSelected: (_) => _toggleMod(0x12, _alt, (v) => setState(() => _alt = v)),
                  ),
                  FilterChip(
                    label: const Text('Shift'),
                    selected: _shift,
                    onSelected: (_) => _toggleMod(0x10, _shift, (v) => setState(() => _shift = v)),
                  ),
                  FilterChip(
                    label: const Text('Win / Super'),
                    selected: _win,
                    onSelected: (_) => _toggleMod(0x5B, _win, (v) => setState(() => _win = v)),
                  ),
                ],
              ),
            ],
          ),
        ),

        const SizedBox(height: 16),

        // Navigation Arrows
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: RootMoteTokens.surface,
            borderRadius: BorderRadius.circular(RootMoteTokens.radiusSurface),
            border: Border.all(color: RootMoteTokens.border),
          ),
          child: Column(
            children: [
              _ArrowBtn(Icons.keyboard_arrow_up_rounded, () => widget.client.sendKeyTap(0x26)),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _ArrowBtn(Icons.keyboard_arrow_left_rounded, () => widget.client.sendKeyTap(0x25)),
                  const SizedBox(width: 10),
                  _ArrowBtn(Icons.keyboard_arrow_down_rounded, () => widget.client.sendKeyTap(0x28)),
                  const SizedBox(width: 10),
                  _ArrowBtn(Icons.keyboard_arrow_right_rounded, () => widget.client.sendKeyTap(0x27)),
                ],
              ),
            ],
          ),
        ),

        const SizedBox(height: 16),

        // Media & Volume
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: RootMoteTokens.surface,
            borderRadius: BorderRadius.circular(RootMoteTokens.radiusSurface),
            border: Border.all(color: RootMoteTokens.border),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _ArrowBtn(Icons.volume_down_rounded, () => widget.client.sendKeyTap(0xAE)),
              _ArrowBtn(Icons.volume_off_rounded, () => widget.client.sendKeyTap(0xAD)),
              _ArrowBtn(Icons.volume_up_rounded, () => widget.client.sendKeyTap(0xAF)),
              _ArrowBtn(Icons.skip_previous_rounded, () => widget.client.sendKeyTap(0xB1)),
              _ArrowBtn(Icons.play_arrow_rounded, () => widget.client.sendKeyTap(0xB3)),
              _ArrowBtn(Icons.skip_next_rounded, () => widget.client.sendKeyTap(0xB0)),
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
                'Vos raccourcis configurés',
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
                  color: RootMoteTokens.surface,
                  borderRadius: BorderRadius.circular(RootMoteTokens.radiusControl),
                  border: Border.all(color: RootMoteTokens.border),
                ),
                child: ListTile(
                  leading: const Icon(Icons.bolt_rounded, color: RootMoteTokens.signal),
                  title: Text(m.label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
                  subtitle: m.text != null
                      ? Text(m.text!, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12))
                      : null,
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
        side: const BorderSide(color: RootMoteTokens.border),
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
