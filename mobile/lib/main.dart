import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'core/client.dart';
import 'core/cloud_service.dart';
import 'core/theme.dart';
import 'core/transfer_manager.dart';
import 'ui/account_screen.dart';
import 'ui/connect_screen.dart';
import 'ui/control_hub_screen.dart';
import 'ui/onboarding_screen.dart';
import 'ui/tools_hub_screen.dart';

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
  final CloudService _cloud = CloudService();
  late final TransferManager _transfers = TransferManager(_client);
  int _tabIndex = 0;
  bool _wasConnected = false;
  bool _showOnboarding = false;
  bool _prefsLoaded = false;

  @override
  void initState() {
    super.initState();
    _client.addListener(_onUpdate);
    _cloud.addListener(_onUpdate);
    _client.startDiscovery();
    _cloud.init();
    _checkOnboarding();
  }

  Future<void> _checkOnboarding() async {
    final prefs = await SharedPreferences.getInstance();
    final done = prefs.getBool('rootmote_onboarded') ?? false;
    if (mounted) {
      setState(() {
        _showOnboarding = !done;
        _prefsLoaded = true;
      });
    }
  }

  Future<void> _finishOnboarding() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('rootmote_onboarded', true);
    if (mounted) setState(() => _showOnboarding = false);
  }

  void _onUpdate() {
    if (!mounted) return;
    if (_client.isConnected && !_wasConnected) {
      // Switch cleanly to Control tab on new connection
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
    _client.removeListener(_onUpdate);
    _cloud.removeListener(_onUpdate);
    _client.disconnect();
    _client.dispose();
    _cloud.dispose();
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
    if (!_prefsLoaded) {
      return const Scaffold(backgroundColor: RootMoteTokens.bg);
    }
    if (_showOnboarding) {
      return OnboardingScreen(onComplete: _finishOnboarding);
    }
    final pages = [
      ConnectScreen(client: _client),
      ControlHubScreen(client: _client),
      ToolsHubScreen(client: _client, transfers: _transfers),
      AccountScreen(client: _client, cloud: _cloud),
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
              icon: Icon(Icons.devices_outlined),
              selectedIcon: Icon(Icons.devices_rounded),
              label: 'Appareils',
            ),
            NavigationDestination(
              icon: Icon(Icons.sports_esports_outlined),
              selectedIcon: Icon(Icons.sports_esports_rounded),
              label: 'Contrôle',
            ),
            NavigationDestination(
              icon: Icon(Icons.grid_view_outlined),
              selectedIcon: Icon(Icons.grid_view_rounded),
              label: 'Outils',
            ),
            NavigationDestination(
              icon: Icon(Icons.person_outline_rounded),
              selectedIcon: Icon(Icons.person_rounded),
              label: 'Compte',
            ),
          ],
        ),
      ),
    );
  }
}
