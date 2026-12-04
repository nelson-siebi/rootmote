import 'package:flutter/material.dart';

import '../core/client.dart';
import '../core/theme.dart';
import 'gamepad_screen.dart';
import 'keyboard_screen.dart';
import 'touchpad_screen.dart';

enum _ControlView { mouse, keyboard, gamepad }

/// Onglet Contrôle : bascule proprement entre Touchpad, Clavier et Hub Manettes
/// sans encombrer la barre de navigation principale.
class ControlHubScreen extends StatefulWidget {
  final RootMoteClient client;
  const ControlHubScreen({super.key, required this.client});

  @override
  State<ControlHubScreen> createState() => _ControlHubScreenState();
}

class _ControlHubScreenState extends State<ControlHubScreen> {
  _ControlView _view = _ControlView.mouse;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
          child: SizedBox(
            width: double.infinity,
            child: SegmentedButton<_ControlView>(
              showSelectedIcon: false,
              style: ButtonStyle(
                backgroundColor: WidgetStateProperty.resolveWith(
                  (s) => s.contains(WidgetState.selected)
                      ? RootMoteTokens.raisedOf(context)
                      : RootMoteTokens.surfaceOf(context),
                ),
                side: WidgetStatePropertyAll(
                  BorderSide(color: RootMoteTokens.borderOf(context)),
                ),
              ),
              segments: const [
                ButtonSegment(
                  value: _ControlView.mouse,
                  icon: Icon(Icons.touch_app_rounded, size: 17),
                  label: Text('Souris'),
                ),
                ButtonSegment(
                  value: _ControlView.keyboard,
                  icon: Icon(Icons.keyboard_rounded, size: 17),
                  label: Text('Clavier'),
                ),
                ButtonSegment(
                  value: _ControlView.gamepad,
                  icon: Icon(Icons.sports_esports_rounded, size: 17),
                  label: Text('Manettes'),
                ),
              ],
              selected: {_view},
              onSelectionChanged: (s) => setState(() => _view = s.first),
            ),
          ),
        ),
        Expanded(
          child: IndexedStack(
            index: _view.index,
            children: [
              TouchpadScreen(client: widget.client),
              KeyboardScreen(client: widget.client),
              GamepadScreen(client: widget.client),
            ],
          ),
        ),
      ],
    );
  }
}
