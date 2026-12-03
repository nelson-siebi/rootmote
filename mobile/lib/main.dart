import 'package:flutter/material.dart';
import 'core/client.dart';
import 'core/theme.dart';
import 'ui/connect_screen.dart';
import 'ui/gamepad_screen.dart';
import 'ui/keyboard_screen.dart';
import 'ui/touchpad_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const RootMoteApp());
}

class RootMoteApp extends StatelessWidget {
  const RootMoteApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'RootMote',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: RootMoteTokens.buildTheme(),
      home: const RootMoteHome(),
    );
  }
}

class RootMoteHome extends StatefulWidget {
  const RootMoteHome({super.key});

  @override
  State<RootMoteHome> createState() => _RootMoteHomeState();
}

class _RootMoteHomeState extends State<RootMoteHome> {
  final RootMoteClient _client = RootMoteClient();
  int _tabIndex = 0;

  bool _wasConnected = false;

  @override
  void initState() {
    super.initState();
    _client.addListener(_onClientUpdate);
    _client.startDiscovery();
  }

  void _onClientUpdate() {
    if (!mounted) return;
    if (_client.isConnected && !_wasConnected) {
      // Automatically switch to Touchpad when a new connection succeeds
      _tabIndex = 1;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Connecté à ${_client.serverName} (${_modeLabel(_client.mode)})'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
    _wasConnected = _client.isConnected;
    setState(() {});
  }

  @override
  void dispose() {
    _client.removeListener(_onClientUpdate);
    _client.disconnect();
    _client.dispose();
    super.dispose();
  }

  String _modeLabel(TransportMode mode) {
    switch (mode) {
      case TransportMode.wifi:
        return 'Wi-Fi';
      case TransportMode.usb:
        return 'USB';
      case TransportMode.bluetooth:
        return 'Bluetooth';
      case TransportMode.internet:
        return 'Internet';
      case TransportMode.none:
        return 'Hors ligne';
    }
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      ConnectScreen(client: _client),
      TouchpadScreen(client: _client),
      KeyboardScreen(client: _client),
      GamepadScreen(client: _client),
    ];

    return Scaffold(
      appBar: AppBar(
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, thickness: 1, color: RootMoteTokens.border),
        ),
        title: Row(
          children: [
            Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _client.isConnected
                    ? RootMoteTokens.signal
                    : RootMoteTokens.textMuted,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _client.isConnected
                    ? '${_client.serverName} · ${_modeLabel(_client.mode)}'
                    : 'RootMote',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.2,
                  color: RootMoteTokens.textPrimary,
                ),
              ),
            ),
          ],
        ),
        actions: [
          if (_client.isConnected) ...[
            Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: RootMoteTokens.signalDim,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: RootMoteTokens.signal.withValues(alpha: 0.35),
                  ),
                ),
                child: Text(
                  '${_client.pingMs} ms',
                  style: RootMoteTokens.tabular.copyWith(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: RootMoteTokens.signal,
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Déconnecter du PC',
              icon: const Icon(
                Icons.link_off_rounded,
                color: RootMoteTokens.textSecondary,
              ),
              onPressed: _client.disconnect,
            ),
          ],
        ],
      ),
      body: IndexedStack(index: _tabIndex, children: pages),
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: RootMoteTokens.border)),
        ),
        child: NavigationBar(
          height: 68,
          selectedIndex: _tabIndex,
          onDestinationSelected: (i) => setState(() => _tabIndex = i),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.hub_outlined),
              selectedIcon: Icon(Icons.hub_rounded),
              label: 'Connexion',
            ),
            NavigationDestination(
              icon: Icon(Icons.touch_app_outlined),
              selectedIcon: Icon(Icons.touch_app_rounded),
              label: 'Souris',
            ),
            NavigationDestination(
              icon: Icon(Icons.keyboard_outlined),
              selectedIcon: Icon(Icons.keyboard_rounded),
              label: 'Clavier',
            ),
            NavigationDestination(
              icon: Icon(Icons.sports_esports_outlined),
              selectedIcon: Icon(Icons.sports_esports_rounded),
              label: 'Manette',
            ),
          ],
        ),
      ),
    );
  }
}
