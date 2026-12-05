import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../core/client.dart';
import '../core/protocol.dart';
import '../core/theme.dart';

class ConnectScreen extends StatefulWidget {
  final RootMoteClient client;
  const ConnectScreen({super.key, required this.client});

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  final _ipCtrl = TextEditingController(text: '192.168.1.');
  final _tcpCtrl = TextEditingController(text: '9876');
  final _udpCtrl = TextEditingController(text: '9877');
  final _pinCtrl = TextEditingController();

  @override
  void dispose() {
    _ipCtrl.dispose();
    _tcpCtrl.dispose();
    _udpCtrl.dispose();
    _pinCtrl.dispose();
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
      backgroundColor: RootMoteTokens.surface,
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
      backgroundColor: RootMoteTokens.surface,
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
                    style: const TextStyle(
                      fontSize: 13,
                      color: RootMoteTokens.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (devices.isEmpty && !loading)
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
                    )
                  else
                    ...devices.map(
                      (d) => ListTile(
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
          style: const TextStyle(
            fontSize: 13,
            color: RootMoteTokens.textSecondary,
          ),
        ),

        const SizedBox(height: 22),

        // Connected Status Banner OR Nearby PC Auto-Discovery
        if (client.isConnected)
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: RootMoteTokens.signalDim,
              borderRadius: BorderRadius.circular(RootMoteTokens.radiusSurface),
              border: Border.all(
                color: RootMoteTokens.signal.withValues(alpha: 0.55),
              ),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.check_circle_rounded,
                  color: RootMoteTokens.signal,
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
                          color: RootMoteTokens.signal,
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
                ? const Row(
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
                                color: RootMoteTokens.textSecondary,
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
                      const Text(
                        'PC détecté à proximité',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: RootMoteTokens.signal,
                        ),
                      ),
                      const SizedBox(height: 10),
                      ...pcs.map(
                        (pc) => Row(
                          children: [
                            const Icon(Icons.computer_rounded, size: 28),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    pc.name,
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    pc.ip,
                                    style: RootMoteTokens.tabular.copyWith(
                                      fontSize: 12,
                                      color: RootMoteTokens.textSecondary,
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
                              child: const Text('Connecter'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
          ),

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

        const Text(
          'Autres modes de connexion',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: RootMoteTokens.textSecondary,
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
              style: const TextStyle(
                fontSize: 11,
                color: RootMoteTokens.textSecondary,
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
                    style: const TextStyle(
                      fontSize: 12,
                      color: RootMoteTokens.textSecondary,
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
