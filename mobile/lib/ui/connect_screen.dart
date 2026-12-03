import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../core/client.dart';
import '../core/protocol.dart';
import '../core/theme.dart';

enum _ConnectTab { wifi, usb, bluetooth, internet }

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

  _ConnectTab _tab = _ConnectTab.wifi;
  List<BluetoothDeviceInfo> _btDevices = [];
  bool _loadingBt = false;
  String? _btStatus;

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
        const SnackBar(
          content: Text('Autorisez la caméra puis appuyez à nouveau sur Scanner QR Code.'),
        ),
      );
      return;
    }
    if (!mounted) return;
    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const _QrScannerPage()),
    );
    if (result == null) return;
    final parsed = PairingUri.parse(result);
    if (parsed == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('QR Code non reconnu. Scannez celui affiché par rootmote-server.'),
          ),
        );
      }
      return;
    }
    _ipCtrl.text = parsed.ip;
    _tcpCtrl.text = parsed.tcpPort.toString();
    _udpCtrl.text = parsed.udpPort.toString();
    _pinCtrl.text = parsed.pin.toString();

    await widget.client.connectWifi(
      ip: parsed.ip,
      tcpPort: parsed.tcpPort,
      udpPort: parsed.udpPort,
      pin: parsed.pin,
      serverName: parsed.name,
    );
  }

  Future<void> _loadBluetooth() async {
    setState(() {
      _loadingBt = true;
      _btStatus = 'Recherche des appareils appairés...';
    });
    final list = await widget.client.getPairedBluetoothDevices();
    if (mounted) {
      setState(() {
        _btDevices = list;
        _loadingBt = false;
        _btStatus = list.isEmpty
            ? 'Aucun appareil appairé trouvé (vérifiez que le Bluetooth est activé et la permission « Appareils à proximité » autorisée).'
            : '${list.length} appareil(s) appairé(s) détecté(s).';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final client = widget.client;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
      children: [
        if (client.isConnected) ...[
          Container(
            padding: const EdgeInsets.all(14),
            margin: const EdgeInsets.only(bottom: 18),
            decoration: BoxDecoration(
              color: RootMoteTokens.signalDim,
              borderRadius: BorderRadius.circular(RootMoteTokens.radiusControl),
              border: Border.all(
                color: RootMoteTokens.signal.withValues(alpha: 0.5),
              ),
            ),
            child: Row(
              children: [
                const Icon(Icons.check_circle_rounded, color: RootMoteTokens.signal, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Connecté à ${client.serverName} (${client.pingMs} ms)\nUtilisez les onglets Souris, Clavier ou Manette ci-dessous.',
                    style: const TextStyle(fontSize: 13, color: RootMoteTokens.textPrimary, height: 1.35),
                  ),
                ),
                TextButton(
                  onPressed: client.disconnect,
                  child: const Text('Quitter'),
                ),
              ],
            ),
          ),
        ],

        // Auto-discovered PCs on Wi-Fi (1-tap instant connect!)
        if (client.discoveredPcs.isNotEmpty && !client.isConnected) ...[
          Container(
            padding: const EdgeInsets.all(14),
            margin: const EdgeInsets.only(bottom: 16),
            decoration: BoxDecoration(
              color: RootMoteTokens.surface,
              borderRadius: BorderRadius.circular(RootMoteTokens.radiusSurface),
              border: Border.all(color: RootMoteTokens.signal.withValues(alpha: 0.6)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.wifi_find_rounded, size: 18, color: RootMoteTokens.signal),
                    SizedBox(width: 8),
                    Text(
                      'PC détecté sur votre Wi-Fi',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: RootMoteTokens.signal,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ...client.discoveredPcs.map(
                  (pc) => ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.computer_rounded, color: RootMoteTokens.textPrimary),
                    title: Text(pc.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text(
                      '${pc.ip} · PIN ${pc.pin}',
                      style: RootMoteTokens.tabular.copyWith(
                        fontSize: 12,
                        color: RootMoteTokens.textSecondary,
                      ),
                    ),
                    trailing: FilledButton(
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
                  ),
                ),
              ],
            ),
          ),
        ],

        // Direct Primary Pairing Strip
        const Text(
          'Connecter un PC',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.4,
            color: RootMoteTokens.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          'Scannez le QR Code du serveur PC ou branchez votre câble USB.',
          style: TextStyle(fontSize: 13, color: RootMoteTokens.textSecondary),
        ),
        const SizedBox(height: 16),

        Row(
          children: [
            Expanded(
              flex: 3,
              child: FilledButton.icon(
                onPressed: client.isConnecting ? null : _openQrScanner,
                icon: const Icon(Icons.qr_code_scanner_rounded, size: 20),
                label: const Text('Scanner QR Code'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 46),
                  side: const BorderSide(color: RootMoteTokens.border),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(RootMoteTokens.radiusControl),
                  ),
                ),
                onPressed: client.isConnecting
                    ? null
                    : () => client.connectUsb(
                          tcpPort: int.tryParse(_tcpCtrl.text) ?? 9876,
                          pin: int.tryParse(_pinCtrl.text) ?? 0,
                        ),
                icon: const Icon(Icons.usb_rounded, size: 20),
                label: const Text('USB Direct'),
              ),
            ),
          ],
        ),

        if (client.error != null) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: RootMoteTokens.dangerDim,
              borderRadius: BorderRadius.circular(RootMoteTokens.radiusControl),
              border: Border.all(
                color: RootMoteTokens.danger.withValues(alpha: 0.5),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.error_outline_rounded, color: RootMoteTokens.danger, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${client.error!}\nVérifiez que rootmote-server tourne sur le PC.',
                    style: const TextStyle(fontSize: 13, color: Color(0xFFFCA5A5)),
                  ),
                ),
              ],
            ),
          ),
        ],

        const SizedBox(height: 24),

        // Segmented Transport Switcher (replaces repetitive stacked cards)
        SegmentedButton<_ConnectTab>(
          showSelectedIcon: false,
          style: ButtonStyle(
            backgroundColor: WidgetStateProperty.resolveWith((s) =>
                s.contains(WidgetState.selected)
                    ? RootMoteTokens.surfaceRaised
                    : RootMoteTokens.surface),
            side: const WidgetStatePropertyAll(
              BorderSide(color: RootMoteTokens.border),
            ),
            shape: WidgetStatePropertyAll(
              RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(RootMoteTokens.radiusControl),
              ),
            ),
          ),
          segments: const [
            ButtonSegment(value: _ConnectTab.wifi, label: Text('Wi-Fi')),
            ButtonSegment(value: _ConnectTab.usb, label: Text('USB')),
            ButtonSegment(value: _ConnectTab.bluetooth, label: Text('BT')),
            ButtonSegment(value: _ConnectTab.internet, label: Text('Web')),
          ],
          selected: {_tab},
          onSelectionChanged: (set) {
            final next = set.first;
            setState(() => _tab = next);
            if (next == _ConnectTab.bluetooth && _btDevices.isEmpty) {
              _loadBluetooth();
            }
          },
        ),

        const SizedBox(height: 14),

        // Active Transport Panel (single elevation via 1px border)
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: RootMoteTokens.surface,
            borderRadius: BorderRadius.circular(RootMoteTokens.radiusSurface),
            border: Border.all(color: RootMoteTokens.border),
          ),
          child: _buildActivePanel(client),
        ),
      ],
    );
  }

  Widget _buildActivePanel(RootMoteClient client) {
    switch (_tab) {
      case _ConnectTab.wifi:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Connexion manuelle Wi-Fi',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            const Text(
              'Canal TCP pour le clavier et UDP 120 Hz pour la souris et la manette.',
              style: TextStyle(fontSize: 12, color: RootMoteTokens.textSecondary),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _ipCtrl,
              style: RootMoteTokens.tabular,
              decoration: const InputDecoration(
                labelText: 'Adresse IP locale du PC',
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
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: client.isConnecting
                    ? null
                    : () => client.connectWifi(
                          ip: _ipCtrl.text.trim(),
                          tcpPort: int.tryParse(_tcpCtrl.text) ?? 9876,
                          udpPort: int.tryParse(_udpCtrl.text) ?? 9877,
                          pin: int.tryParse(_pinCtrl.text) ?? 0,
                        ),
                child: client.isConnecting
                    ? const SizedBox(
                        height: 18,
                        width: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Se connecter au PC'),
              ),
            ),
          ],
        );

      case _ConnectTab.usb:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Tunnel USB haute vitesse (ADB)',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            const Text(
              'Branchez votre téléphone en USB avec le débogage USB activé. Le serveur PC configure automatiquement le tunnel local (latence < 1 ms).',
              style: TextStyle(fontSize: 13, color: RootMoteTokens.textSecondary, height: 1.4),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: client.isConnecting
                    ? null
                    : () => client.connectUsb(
                          tcpPort: int.tryParse(_tcpCtrl.text) ?? 9876,
                          pin: int.tryParse(_pinCtrl.text) ?? 0,
                        ),
                icon: const Icon(Icons.usb_rounded),
                label: const Text('Ouvrir la session USB'),
              ),
            ),
          ],
        );

      case _ConnectTab.bluetooth:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Appareils Bluetooth appairés',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                ),
                TextButton.icon(
                  onPressed: _loadingBt ? null : _loadBluetooth,
                  icon: _loadingBt
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh_rounded, size: 18),
                  label: Text(_loadingBt ? 'Scan...' : 'Actualiser'),
                ),
              ],
            ),
            if (_loadingBt || (client.isConnecting && _tab == _ConnectTab.bluetooth))
              const Padding(
                padding: EdgeInsets.only(top: 6, bottom: 8),
                child: ClipRRect(
                  borderRadius: BorderRadius.all(Radius.circular(4)),
                  child: LinearProgressIndicator(minHeight: 3),
                ),
              ),
            if (_btStatus != null)
              Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 8),
                child: Text(
                  _btStatus!,
                  style: const TextStyle(fontSize: 12, color: RootMoteTokens.textSecondary),
                ),
              ),
            if (_btDevices.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: OutlinedButton.icon(
                  onPressed: client.openBluetoothSettings,
                  icon: const Icon(Icons.settings_bluetooth_rounded, size: 18),
                  label: const Text('Ouvrir les réglages Bluetooth'),
                ),
              )
            else
              ..._btDevices.map(
                (d) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.computer_rounded, color: RootMoteTokens.textSecondary),
                  title: Text(d.name, style: const TextStyle(fontSize: 14)),
                  subtitle: Text(
                    d.address,
                    style: RootMoteTokens.tabular.copyWith(
                      fontSize: 12,
                      color: RootMoteTokens.textSecondary,
                    ),
                  ),
                  trailing: FilledButton.tonal(
                    onPressed: () => client.connectBluetooth(
                      address: d.address,
                      name: d.name,
                      pin: int.tryParse(_pinCtrl.text) ?? 0,
                    ),
                    child: const Text('Connecter'),
                  ),
                ),
              ),
          ],
        );

      case _ConnectTab.internet:
        return const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Relais Internet P2P (V2)',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            SizedBox(height: 6),
            Text(
              'Le protocole binaire RootMote est prêt pour la connexion à distance via Internet (WebRTC / relais chiffré). Cette couche sera activée dans la V2 sans changer l’interface.',
              style: TextStyle(fontSize: 13, color: RootMoteTokens.textSecondary, height: 1.4),
            ),
          ],
        );
    }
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
            icon: Icon(_torchOn ? Icons.flash_on_rounded : Icons.flash_off_rounded),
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
                  const Icon(Icons.videocam_off_rounded, size: 48, color: RootMoteTokens.danger),
                  const SizedBox(height: 12),
                  const Text(
                    'Caméra non initialisée',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Après avoir autorisé la caméra, appuyez sur Réessayer.\n(${error.errorCode.name})',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 13, color: RootMoteTokens.textSecondary),
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: _retryCamera,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('Réessayer la caméra'),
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
