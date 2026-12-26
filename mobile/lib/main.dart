import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/client.dart';
import 'core/cloud_service.dart';
import 'core/media_bridge.dart';
import 'core/theme.dart';
import 'core/transfer_manager.dart';
import 'core/update_service.dart';
import 'ui/account_screen.dart';
import 'ui/ad_banner.dart';
import 'ui/connect_screen.dart';
import 'ui/control_hub_screen.dart';
import 'ui/onboarding_screen.dart';
import 'ui/tools_hub_screen.dart';
import 'ui/transfers_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const RootMoteApp());
}

class RootMoteApp extends StatefulWidget {
  const RootMoteApp({super.key});

  @override
  State<RootMoteApp> createState() => _RootMoteAppState();
}

class _RootMoteAppState extends State<RootMoteApp> {
  final ThemeController _themeCtrl = ThemeController();

  @override
  void initState() {
    super.initState();
    _themeCtrl.load();
  }

  @override
  void dispose() {
    _themeCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _themeCtrl,
      builder: (context, _) {
        return MaterialApp(
          title: 'RootMote',
          debugShowCheckedModeBanner: false,
          themeMode: _themeCtrl.mode,
          theme: RootMoteTokens.buildLightTheme(),
          darkTheme: RootMoteTokens.buildTheme(),
          home: RootMoteHome(themeCtrl: _themeCtrl),
        );
      },
    );
  }
}

class RootMoteHome extends StatefulWidget {
  final ThemeController themeCtrl;
  const RootMoteHome({super.key, required this.themeCtrl});

  @override
  State<RootMoteHome> createState() => _RootMoteHomeState();
}

class _RootMoteHomeState extends State<RootMoteHome>
    with WidgetsBindingObserver {
  final RootMoteClient _client = RootMoteClient();
  final CloudService _cloud = CloudService();
  late final TransferManager _transfers = TransferManager(_client);
  int _tabIndex = 0;
  bool _wasConnected = false;
  bool _showOnboarding = false;
  bool _prefsLoaded = false;
  bool _authPromptShown = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _client.addListener(_onUpdate);
    _cloud.addListener(_onUpdate);
    MobileMediaBridge.instance.attach(_client);
    _client.startDiscovery();
    _initSession();
  }

  Future<void> _initSession() async {
    final prefs = await SharedPreferences.getInstance();
    final done = prefs.getBool('rootmote_onboarded') ?? false;
    if (mounted) {
      setState(() {
        _showOnboarding = !done;
        _prefsLoaded = true;
      });
    }
    // Load cloud config, plans & ads in background so app opens instantaneously (<100ms)
    _cloud.init().then((_) {
      if (mounted && done) {
        _maybePromptAuth();
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Automatically restore last PC session after sleep or app switch
      _client.reconnectIfNeeded();
      _cloud.fetchPublicConfigAndPlans();
      UpdateService.instance.checkForUpdates(cloudUrl: _cloud.cloudUrl);
    }
  }

  Future<void> _finishOnboarding() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('rootmote_onboarded', true);
    if (mounted) {
      setState(() => _showOnboarding = false);
      _maybePromptAuth();
    }
  }

  void _maybePromptAuth() {
    if (_authPromptShown || _cloud.isLoggedIn) return;
    _authPromptShown = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _cloud.isLoggedIn) return;
      showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (ctx) {
          final signal = RootMoteTokens.signalOf(ctx);
          return Padding(
            padding: const EdgeInsets.fromLTRB(22, 4, 22, 26),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.verified_user_outlined, color: signal),
                    const SizedBox(width: 10),
                    const Text(
                      'Connectez votre compte RootMote',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Accédez à vos PC à distance par Internet, synchronisez vos appareils et débloquez l’expérience Pro sans publicité.',
                  style: TextStyle(
                    fontSize: 13.5,
                    color: RootMoteTokens.textSecondaryOf(context),
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('Continuer sans compte'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton(
                        onPressed: () {
                          Navigator.pop(ctx);
                          setState(() => _tabIndex = 3);
                        },
                        child: const Text('Se connecter'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      );
    });
  }

  void _onUpdate() {
    if (!mounted) return;
    if (_client.isConnected && !_wasConnected) {
      _tabIndex = 1;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Connecté à ${_client.serverName} (${_modeLabel(_client.mode)})',
          ),
          duration: const Duration(seconds: 2),
        ),
      );
    }
    _wasConnected = _client.isConnected;
    setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _client.removeListener(_onUpdate);
    _cloud.removeListener(_onUpdate);
    _client.disconnect(userInitiated: true);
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
      return Scaffold(backgroundColor: RootMoteTokens.bgOf(context));
    }
    if (_showOnboarding) {
      return OnboardingScreen(onComplete: _finishOnboarding);
    }
    final pages = [
      ConnectScreen(
        client: _client,
        cloud: _cloud,
        onOpenAccount: () => setState(() => _tabIndex = 3),
      ),
      ControlHubScreen(client: _client),
      ToolsHubScreen(client: _client, transfers: _transfers),
      AccountScreen(
        client: _client,
        cloud: _cloud,
        themeCtrl: widget.themeCtrl,
      ),
    ];

    final signal = RootMoteTokens.signalOf(context);
    final border = RootMoteTokens.borderOf(context);

    return Scaffold(
      appBar: AppBar(
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, thickness: 1, color: border),
        ),
        title: Row(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              width: 9,
              height: 9,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _client.isConnected ? signal : RootMoteTokens.textMutedOf(context),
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
                ),
              ),
            ),
          ],
        ),
        actions: [
          ListenableBuilder(
            listenable: _transfers,
            builder: (ctx, _) {
              final activeCount = _transfers.tasks
                  .where(
                    (t) =>
                        t.status == TransferStatus.running ||
                        t.status == TransferStatus.verifying,
                  )
                  .length;
              return IconButton(
                tooltip: 'Transferts & Historique',
                icon: Badge(
                  isLabelVisible: activeCount > 0,
                  label: Text('$activeCount'),
                  child: const Icon(Icons.swap_vert_circle_outlined),
                ),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => TransfersScreen(manager: _transfers),
                  ),
                ),
              );
            },
          ),
          if (_client.isConnected) ...[
            Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: signal.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: signal.withValues(alpha: 0.35)),
                ),
                child: Text(
                  '${_client.pingMs} ms',
                  style: RootMoteTokens.tabular.copyWith(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: signal,
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Déconnecter du PC',
              icon: const Icon(Icons.link_off_rounded),
              onPressed: () => _client.disconnect(userInitiated: true),
            ),
          ] else if (_client.canAutoReconnect) ...[
            TextButton.icon(
              onPressed: _client.reconnectIfNeeded,
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: const Text('Reconnecter', style: TextStyle(fontSize: 12)),
            ),
          ],
        ],
      ),
      body: Column(
        children: [
          ListenableBuilder(
            listenable: _transfers,
            builder: (ctx, _) {
              final active = _transfers.tasks
                  .where(
                    (t) =>
                        t.status == TransferStatus.running ||
                        t.status == TransferStatus.verifying ||
                        t.status == TransferStatus.paused,
                  )
                  .toList();
              if (active.isEmpty) return const SizedBox.shrink();
              final first = active.first;
              final pct = (first.progress * 100).round();
              return InkWell(
                onTap: () => Navigator.of(ctx).push(
                  MaterialPageRoute(
                    builder: (_) => TransfersScreen(manager: _transfers),
                  ),
                ),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  color: RootMoteTokens.signalDimOf(ctx),
                  child: Row(
                    children: [
                      Icon(
                        Icons.swap_vert_rounded,
                        size: 16,
                        color: RootMoteTokens.signalOf(ctx),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Transfert : ${first.fileName} ($pct%) · Appuyer pour voir',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: RootMoteTokens.signalOf(ctx),
                          ),
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: RootMoteTokens.signalOf(ctx),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          Expanded(
            child: IndexedStack(index: _tabIndex, children: pages),
          ),
          AdBannerCard(
            cloud: _cloud,
            onUpgradeTap: () => setState(() => _tabIndex = 3),
          ),
        ],
      ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: border)),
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
