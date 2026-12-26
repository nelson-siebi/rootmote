import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../core/client.dart';
import '../core/cloud_service.dart';
import '../core/protocol.dart';
import '../core/theme.dart';
import '../core/update_service.dart';

class ConnectScreen extends StatefulWidget {
  final RootMoteClient client;
  final CloudService? cloud;
  final VoidCallback? onOpenAccount;
  const ConnectScreen({
    super.key,
    required this.client,
    this.cloud,
    this.onOpenAccount,
  });

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  final _ipCtrl = TextEditingController(text: '192.168.1.');
  final _tcpCtrl = TextEditingController(text: '9876');
  final _udpCtrl = TextEditingController(text: '9877');
  final _pinCtrl = TextEditingController();
  final _guestTargetCtrl = TextEditingController();
  final _guestPinCtrl = TextEditingController(text: '0000');
  Timer? _cloudPoll;

  @override
  void initState() {
    super.initState();
    widget.cloud?.addListener(_onCloudChanged);
    widget.cloud?.fetchDevices();
    UpdateService.instance.addListener(_onCloudChanged);
    UpdateService.instance.checkForUpdates(
      cloudUrl: widget.cloud?.cloudUrl ?? 'https://rootmote.izyboost.site',
    );
    _cloudPoll = Timer.periodic(const Duration(seconds: 6), (_) {
      if (mounted && !widget.client.isConnected) {
        widget.cloud?.fetchDevices();
      }
    });
  }

  void _onCloudChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _cloudPoll?.cancel();
    widget.cloud?.removeListener(_onCloudChanged);
    UpdateService.instance.removeListener(_onCloudChanged);
    _ipCtrl.dispose();
    _tcpCtrl.dispose();
    _udpCtrl.dispose();
    _pinCtrl.dispose();
    _guestTargetCtrl.dispose();
    _guestPinCtrl.dispose();
    super.dispose();
  }

  Future<void> _openQrScanner() async {
    final granted = await widget.client.requestCameraPermission();
    if (!granted && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Autorisez la caméra puis réessayez.')),
      );
      return;
    }
    if (!mounted) return;
    final result = await Navigator.of(
      context,
    ).push<String>(MaterialPageRoute(builder: (_) => const _QrScannerPage()));
    if (result == null) return;
    final parsed = PairingUri.parse(result);
    if (parsed == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('QR Code RootMote invalide.')),
        );
      }
      return;
    }
    await widget.client.connectWifi(
      ip: parsed.ip,
      tcpPort: parsed.tcpPort,
      udpPort: parsed.udpPort,
      pin: parsed.pin,
      serverName: parsed.name,
    );
  }

  Future<void> _openManualWifiSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: RootMoteTokens.surfaceOf(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          18,
          20,
          MediaQuery.of(ctx).viewInsets.bottom + 24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Connexion manuelle Wi-Fi',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _ipCtrl,
              style: RootMoteTokens.tabular,
              decoration: const InputDecoration(
                labelText: 'Adresse IP du PC',
                hintText: '192.168.1.42',
              ),
              keyboardType: TextInputType.number,
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _tcpCtrl,
                    style: RootMoteTokens.tabular,
                    decoration: const InputDecoration(labelText: 'TCP'),
                    keyboardType: TextInputType.number,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _udpCtrl,
                    style: RootMoteTokens.tabular,
                    decoration: const InputDecoration(labelText: 'UDP'),
                    keyboardType: TextInputType.number,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _pinCtrl,
                    style: RootMoteTokens.tabular,
                    decoration: const InputDecoration(labelText: 'Code PIN'),
                    keyboardType: TextInputType.number,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () {
                  Navigator.pop(ctx);
                  widget.client.connectWifi(
                    ip: _ipCtrl.text.trim(),
                    tcpPort: int.tryParse(_tcpCtrl.text) ?? 9876,
                    udpPort: int.tryParse(_udpCtrl.text) ?? 9877,
                    pin: int.tryParse(_pinCtrl.text) ?? 0,
                  );
                },
                child: const Text('Se connecter'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openBluetoothSheet() async {
    List<BluetoothDeviceInfo> devices = [];
    bool loading = true;
    String status = 'Recherche des appareils appairés...';

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: RootMoteTokens.surfaceOf(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModal) {
            Future<void> scan() async {
              setModal(() {
                loading = true;
                status = 'Recherche des appareils appairés...';
              });
              final list = await widget.client.getPairedBluetoothDevices();
              if (ctx.mounted) {
                setModal(() {
                  devices = list;
                  loading = false;
                  status = list.isEmpty
                      ? 'Aucun appareil trouvé. Appairez votre PC dans les réglages Bluetooth.'
                      : '${list.length} appareil(s) appairé(s).';
                });
              }
            }

            if (loading &&
                devices.isEmpty &&
                status == 'Recherche des appareils appairés...') {
              Future.microtask(scan);
            }

            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Bluetooth',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: loading ? null : scan,
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        label: const Text('Actualiser'),
                      ),
                    ],
                  ),
                  if (loading) ...[
                    const SizedBox(height: 6),
                    const LinearProgressIndicator(minHeight: 3),
                  ],
                  const SizedBox(height: 10),
                  Text(
                    status,
                    style: TextStyle(
                      fontSize: 13,
                      color: RootMoteTokens.textSecondaryOf(context),
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (devices.isEmpty && !loading)
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: RootMoteTokens.surfaceRaisedOf(context),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Text(
                        '1. Appairez votre PC dans les réglages Bluetooth.\n2. Lancez RootMote sur le PC.\n3. Revenez ici et appuyez sur Actualiser.',
                        style: TextStyle(fontSize: 12.5, height: 1.45),
                      ),
                    )
                  else
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 280),
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: devices.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (_, i) {
                          final d = devices[i];
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.computer_rounded),
                            title: Text(d.name),
                            subtitle: Text(
                              d.address,
                              style: RootMoteTokens.tabular.copyWith(fontSize: 12),
                            ),
                            trailing: FilledButton.tonal(
                              onPressed: () {
                                Navigator.pop(ctx);
                                widget.client.connectBluetooth(
                                  address: d.address,
                                  name: d.name,
                                  pin: int.tryParse(_pinCtrl.text) ?? 0,
                                );
                              },
                              child: const Text('Connecter'),
                            ),
                          );
                        },
                      ),
                    ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: widget.client.openBluetoothSettings,
                      icon: const Icon(
                        Icons.settings_bluetooth_rounded,
                        size: 18,
                      ),
                      label: const Text('Ouvrir les réglages Bluetooth'),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final client = widget.client;
    final pcs = client.discoveredPcs;

    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 22, 18, 24),
      children: [
        // Clean Opening Header
        const Text(
          'RootMote',
          style: TextStyle(
            fontSize: 26,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.6,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          client.isConnected
              ? 'Connecté à ${client.serverName} · ${client.playerName}'
              : 'Pseudo : ${client.playerName} · Sélectionnez un PC.',
          style: TextStyle(
            fontSize: 13,
            color: RootMoteTokens.textSecondaryOf(context),
          ),
        ),

        const SizedBox(height: 22),

        if (UpdateService.instance.hasUpdate ||
            UpdateService.instance.downloading) ...[
          Container(
            margin: const EdgeInsets.only(bottom: 16),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: RootMoteTokens.signalDimOf(context),
              borderRadius: BorderRadius.circular(RootMoteTokens.radiusControl),
              border: Border.all(
                color: RootMoteTokens.signalOf(context).withValues(alpha: 0.5),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.system_update_rounded,
                      color: RootMoteTokens.signalOf(context),
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        UpdateService.instance.downloading
                            ? 'Téléchargement de la mise à jour…'
                            : 'Mise à jour v${UpdateService.instance.remoteVersion} disponible',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13.5,
                        ),
                      ),
                    ),
                    if (!UpdateService.instance.downloading)
                      IconButton(
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 24,
                          minHeight: 24,
                        ),
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: UpdateService.instance.dismissBanner,
                      ),
                  ],
                ),
                if (UpdateService.instance.downloading) ...[
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: UpdateService.instance.progress > 0
                        ? UpdateService.instance.progress
                        : null,
                  ),
                ] else ...[
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: UpdateService.instance.downloadAndInstall,
                      icon: const Icon(Icons.download_rounded, size: 17),
                      label: const Text('Télécharger et installer'),
                    ),
                  ),
                ],
                if (UpdateService.instance.error != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    UpdateService.instance.error!,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: RootMoteTokens.danger,
                    ),
                  ),
                  const SizedBox(height: 6),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: UpdateService.instance.openDownloadInBrowser,
                      icon: const Icon(Icons.open_in_browser_rounded, size: 17),
                      label: const Text('Ouvrir dans le navigateur'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],

        // Connected Status Banner OR Nearby PC Auto-Discovery
        if (client.isConnected)
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: RootMoteTokens.signalDimOf(context),
              borderRadius: BorderRadius.circular(RootMoteTokens.radiusSurface),
              border: Border.all(
                color: RootMoteTokens.signalOf(context).withValues(alpha: 0.55),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.check_circle_rounded,
                  color: RootMoteTokens.signalOf(context),
                  size: 28,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        client.serverName,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${switch (client.mode) {
                          TransportMode.wifi => "Wi-Fi",
                          TransportMode.usb => "USB",
                          TransportMode.bluetooth => "Bluetooth",
                          TransportMode.internet => "Internet Cloud",
                          TransportMode.none => "Local",
                        }} · ${client.pingMs} ms · ${client.playerName}',
                        style: RootMoteTokens.tabular.copyWith(
                          fontSize: 12,
                          color: RootMoteTokens.signalOf(context),
                        ),
                      ),
                    ],
                  ),
                ),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: RootMoteTokens.borderOf(context)),
                  ),
                  onPressed: () => client.disconnect(userInitiated: true),
                  child: const Text('Déconnecter'),
                ),
              ],
            ),
          )
        else
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: RootMoteTokens.surfaceOf(context),
              borderRadius: BorderRadius.circular(RootMoteTokens.radiusSurface),
              border: Border.all(
                color: pcs.isNotEmpty
                    ? RootMoteTokens.signalOf(context).withValues(alpha: 0.6)
                    : RootMoteTokens.borderOf(context),
              ),
            ),
            child: pcs.isEmpty
                ? Row(
                    children: [
                      SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Recherche d’un PC sur votre Wi-Fi...',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Lancez Lancer-RootMote.bat sur Windows ou rootmote-server sur Linux.',
                              style: TextStyle(
                                fontSize: 12,
                                color: RootMoteTokens.textSecondaryOf(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${pcs.length} PC détecté(s) sur votre Wi-Fi',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: RootMoteTokens.signalOf(context),
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Rafraîchir Wi-Fi',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                            icon: client.isDiscovering
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : const Icon(Icons.refresh_rounded, size: 18),
                            onPressed: client.isDiscovering ? null : client.restartDiscovery,
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      ...pcs.map((pc) {
                        final thumb = client.getCachedThumb(pc.ip);
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Row(
                            children: [
                              if (thumb != null)
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Image.memory(
                                    thumb,
                                    width: 56,
                                    height: 36,
                                    fit: BoxFit.cover,
                                  ),
                                )
                              else
                                const Icon(Icons.computer_rounded, size: 28),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      pc.name,
                                      style: const TextStyle(
                                        fontSize: 15.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    Text(
                                      '${pc.ip}:${pc.tcpPort}',
                                      style: RootMoteTokens.tabular.copyWith(
                                        fontSize: 12,
                                        color: RootMoteTokens.textSecondaryOf(context),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              FilledButton(
                                onPressed: client.isConnecting
                                    ? null
                                    : () => client.connectWifi(
                                        ip: pc.ip,
                                        tcpPort: pc.tcpPort,
                                        udpPort: pc.udpPort,
                                        pin: pc.pin,
                                        serverName: pc.name,
                                      ),
                                child: client.isConnecting
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Text('Connecter'),
                              ),
                            ],
                          ),
                        );
                      }),
                    ],
                  ),
          ),

        const SizedBox(height: 16),

        // Cloud / Internet PCs right on the home Devices tab
        if (!client.isConnected) _buildCloudSection(context),

        if (client.error != null) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: RootMoteTokens.dangerDim,
              borderRadius: BorderRadius.circular(RootMoteTokens.radiusControl),
              border: Border.all(
                color: RootMoteTokens.danger.withValues(alpha: 0.45),
              ),
            ),
            child: Text(
              client.error!,
              style: const TextStyle(fontSize: 12, color: Color(0xFFFCA5A5)),
            ),
          ),
        ],

        const SizedBox(height: 22),

        Text(
          'Autres modes de connexion',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: RootMoteTokens.textSecondaryOf(context),
          ),
        ),
        const SizedBox(height: 12),

        // Clean 2x2 Action Grid (no forms dumped on home screen!)
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
          childAspectRatio: 1.55,
          children: [
            _ModeTile(
              icon: Icons.usb_rounded,
              title: 'USB Direct',
              subtitle: 'Câble (< 1 ms)',
              onTap: client.isConnecting
                  ? null
                  : () => client.connectUsb(
                      tcpPort: int.tryParse(_tcpCtrl.text) ?? 9876,
                      pin: int.tryParse(_pinCtrl.text) ?? 0,
                    ),
            ),
            _ModeTile(
              icon: Icons.qr_code_scanner_rounded,
              title: 'QR Code',
              subtitle: 'Scan rapide',
              onTap: client.isConnecting ? null : _openQrScanner,
            ),
            _ModeTile(
              icon: Icons.bluetooth_rounded,
              title: 'Bluetooth',
              subtitle: 'Sans Wi-Fi',
              onTap: client.isConnecting ? null : _openBluetoothSheet,
            ),
            _ModeTile(
              icon: Icons.wifi_rounded,
              title: 'IP Manuelle',
              subtitle: 'Wi-Fi / Avancé',
              onTap: client.isConnecting ? null : _openManualWifiSheet,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildCloudSection(BuildContext context) {
    final cloud = widget.cloud;
    final client = widget.client;
    if (cloud == null) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: RootMoteTokens.surfaceOf(context),
        borderRadius: BorderRadius.circular(RootMoteTokens.radiusSurface),
        border: Border.all(color: RootMoteTokens.borderOf(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!cloud.isLoggedIn)
            Row(
              children: [
                const Icon(Icons.cloud_outlined, size: 24, color: Color(0xFF38BDF8)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Piloter par Internet (Cloud)',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                      ),
                      Text(
                        'Connectez votre compte pour retrouver vos PC à distance.',
                        style: TextStyle(fontSize: 12, color: RootMoteTokens.textSecondaryOf(context)),
                      ),
                    ],
                  ),
                ),
                FilledButton.tonal(
                  onPressed: widget.onOpenAccount,
                  child: const Text('Compte'),
                ),
              ],
            )
          else ...[
            Builder(
              builder: (context) {
                final onlineDevices = cloud.devices.where((d) => d.online).toList();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.public_rounded, size: 16, color: Color(0xFF38BDF8)),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'PC disponibles par Internet (${onlineDevices.length})',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF38BDF8),
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Actualiser Cloud',
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                          icon: const Icon(Icons.refresh_rounded, size: 18),
                          onPressed: cloud.fetchDevices,
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (onlineDevices.isEmpty)
                      Text(
                        'Aucun PC en ligne actuellement. Ouvrez RootMote sur votre PC dans « Connexion Internet ».',
                        style: TextStyle(fontSize: 12, color: RootMoteTokens.textSecondaryOf(context)),
                      )
                    else
                      ...onlineDevices.map((dev) {
                        final thumb = client.getCachedThumb(dev.id);
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Row(
                            children: [
                              if (thumb != null)
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Image.memory(
                                    thumb,
                                    width: 54,
                                    height: 34,
                                    fit: BoxFit.cover,
                                  ),
                                )
                              else
                                Icon(
                                  Icons.computer_rounded,
                                  size: 26,
                                  color: RootMoteTokens.signalOf(context),
                                ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      dev.name,
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    Text(
                                      '${dev.os} · En ligne',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: RootMoteTokens.signalOf(context),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              FilledButton(
                                onPressed: client.isConnecting
                                    ? null
                                    : () => client.connectInternet(
                                        cloudUrl: cloud.cloudUrl,
                                        jwtToken: cloud.token!,
                                        deviceId: dev.id,
                                        serverName: dev.name,
                                      ),
                                child: client.isConnecting
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Text('Connecter'),
                              ),
                            ],
                          ),
                        );
                      }),
                  ],
                );
              },
            ),
          ],
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: RootMoteTokens.surfaceOf(context),
              borderRadius: BorderRadius.circular(RootMoteTokens.radiusControl),
              border: Border.all(color: RootMoteTokens.borderOf(context)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.person_add_alt_1_rounded,
                      size: 16,
                      color: RootMoteTokens.signalOf(context),
                    ),
                    const SizedBox(width: 6),
                    const Text(
                      'Rejoindre le PC d’un autre utilisateur',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Entrez l’ID de partage ou l’email du PC et le code à 4 chiffres (0000 par défaut, ou vide si le PC est sans code).',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: RootMoteTokens.textSecondaryOf(context),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextField(
                        controller: _guestTargetCtrl,
                        decoration: const InputDecoration(
                          isDense: true,
                          labelText: 'ID du PC ou Email',
                          hintText: 'Optionnel si code unique',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: _guestPinCtrl,
                        keyboardType: TextInputType.number,
                        maxLength: 4,
                        decoration: const InputDecoration(
                          isDense: true,
                          counterText: '',
                          labelText: 'Code (4 ch.)',
                          hintText: '0000',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: client.isConnecting
                        ? null
                        : () => client.connectCloudGuest(
                            cloudUrl: cloud.cloudUrl,
                            target: _guestTargetCtrl.text,
                            pin: _guestPinCtrl.text,
                          ),
                    icon: const Icon(Icons.public_rounded, size: 17),
                    label: const Text('Se connecter au PC distant'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ModeTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  const _ModeTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(RootMoteTokens.radiusSurface),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: RootMoteTokens.surfaceOf(context),
          borderRadius: BorderRadius.circular(RootMoteTokens.radiusSurface),
          border: Border.all(color: RootMoteTokens.borderOf(context)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: RootMoteTokens.signalOf(context), size: 22),
            const Spacer(),
            Text(
              title,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
            Text(
              subtitle,
              style: TextStyle(
                fontSize: 11,
                color: RootMoteTokens.textSecondaryOf(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QrScannerPage extends StatefulWidget {
  const _QrScannerPage();

  @override
  State<_QrScannerPage> createState() => _QrScannerPageState();
}

class _QrScannerPageState extends State<_QrScannerPage> {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    formats: const [BarcodeFormat.qrCode],
    autoStart: true,
  );
  bool _handled = false;
  bool _torchOn = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _retryCamera() async {
    try {
      await _controller.stop();
    } catch (_) {}
    await Future<void>.delayed(const Duration(milliseconds: 250));
    if (mounted) {
      await _controller.start();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Scanner le QR Code du PC'),
        actions: [
          IconButton(
            tooltip: 'Lampe torche',
            icon: Icon(
              _torchOn ? Icons.flash_on_rounded : Icons.flash_off_rounded,
            ),
            onPressed: () {
              setState(() => _torchOn = !_torchOn);
              _controller.toggleTorch();
            },
          ),
          IconButton(
            tooltip: 'Redémarrer la caméra',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _retryCamera,
          ),
        ],
      ),
      body: MobileScanner(
        controller: _controller,
        errorBuilder: (context, error, child) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.videocam_off_rounded,
                    size: 48,
                    color: RootMoteTokens.danger,
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Caméra non initialisée',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '(${error.errorCode.name})',
                    style: TextStyle(
                      fontSize: 12,
                      color: RootMoteTokens.textSecondaryOf(context),
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: _retryCamera,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('Réessayer'),
                  ),
                ],
              ),
            ),
          );
        },
        onDetect: (capture) {
          if (_handled) return;
          for (final barcode in capture.barcodes) {
            final value = barcode.rawValue;
            if (value != null && value.startsWith('rootmote://')) {
              _handled = true;
              Navigator.of(context).pop(value);
              break;
            }
          }
        },
      ),
    );
  }
}
