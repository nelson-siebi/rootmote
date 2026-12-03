import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/client.dart';

class KeyboardScreen extends StatefulWidget {
  final RootMoteClient client;
  const KeyboardScreen({super.key, required this.client});

  @override
  State<KeyboardScreen> createState() => _KeyboardScreenState();
}

class _KeyboardScreenState extends State<KeyboardScreen> {
  final _textCtrl = TextEditingController();
  bool _ctrl = false;
  bool _alt = false;
  bool _shift = false;
  bool _win = false;

  @override
  void dispose() {
    _textCtrl.dispose();
    super.dispose();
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

  void _sendTextNow() {
    final txt = _textCtrl.text;
    if (txt.isEmpty) return;
    widget.client.sendText(txt);
    _textCtrl.clear();
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        // Direct UTF-8 text input (supports French accents é, è, à, ç)
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _textCtrl,
                decoration: const InputDecoration(
                  hintText: 'Tapez du texte à envoyer au PC...',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onSubmitted: (_) {
                  _sendTextNow();
                  widget.client.sendKeyTap(0x0D); // Enter
                },
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: _sendTextNow,
              icon: const Icon(Icons.send_rounded, size: 18),
              label: const Text('Envoyer'),
            ),
          ],
        ),

        const SizedBox(height: 14),

        // Sticky Modifiers
        const Text('Modificateurs (maintien)', style: TextStyle(fontSize: 12, color: Colors.white60)),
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

        // Quick shortcuts
        const Text('Raccourcis rapides', style: TextStyle(fontSize: 12, color: Colors.white60)),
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
            // Arrows
            Expanded(
              child: Column(
                children: [
                  const Text('Flèches', style: TextStyle(fontSize: 12, color: Colors.white60)),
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
            // Media Controls
            Expanded(
              child: Column(
                children: [
                  const Text('Média & Volume', style: TextStyle(fontSize: 12, color: Colors.white60)),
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

        // Function keys F1-F12
        const Text('Touches de fonction', style: TextStyle(fontSize: 12, color: Colors.white60)),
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
