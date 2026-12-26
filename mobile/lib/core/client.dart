import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'protocol.dart';

enum TransportMode { none, wifi, usb, bluetooth, internet }

class BluetoothDeviceInfo {
  final String name;
  final String address;
  const BluetoothDeviceInfo({required this.name, required this.address});
}

class DiscoveredPc {
  final String name;
  final String ip;
  final int tcpPort;
  final int udpPort;
  final int pin;
  final DateTime lastSeen;

  const DiscoveredPc({
    required this.name,
    required this.ip,
    required this.tcpPort,
    required this.udpPort,
    required this.pin,
    required this.lastSeen,
  });
}

class _LastTarget {
  final TransportMode mode;
  final String? host;
  final int tcpPort;
  final int udpPort;
  final int pin;
  final String serverName;
  final String? btAddress;
  final String? cloudUrl;
  final String? jwtToken;
  final String? deviceId;
  final String? guestTarget;
  final String? guestPin;

  const _LastTarget({
    required this.mode,
    this.host,
    this.tcpPort = 9876,
    this.udpPort = 0,
    this.pin = 0,
    this.serverName = 'RootMote PC',
    this.btAddress,
    this.cloudUrl,
    this.jwtToken,
    this.deviceId,
    this.guestTarget,
    this.guestPin,
  });
}

class RootMoteClient extends ChangeNotifier {
  static const _btChannel = MethodChannel('com.rootmote/bluetooth');
  static const _hapticChannel = MethodChannel('com.rootmote/haptics');
  static const _keepAliveChannel = MethodChannel('com.rootmote/keepalive');

  Socket? _tcp;
  RawDatagramSocket? _udp;
  RawDatagramSocket? _discoverySocket;
  WebSocketChannel? _ws;
  InternetAddress? _udpHost;
  int _udpPort = 9877;

  final Map<String, DiscoveredPc> _discovered = {};
  List<DiscoveredPc> get discoveredPcs {
    final now = DateTime.now();
    _discovered.removeWhere((_, v) => now.difference(v.lastSeen).inSeconds > 12);
    final list = _discovered.values.toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return list;
  }

  Future<void> restartDiscovery() async {
    _isDiscovering = true;
    _discovered.clear();
    notifyListeners();
    _discoverySocket?.close();
    _discoverySocket = null;
    await startDiscovery();
    Future.delayed(const Duration(seconds: 2), () {
      _isDiscovering = false;
      notifyListeners();
    });
  }

  /// Starts listening for RootMote PC UDP beacons on port 9878 (1-tap Wi-Fi discovery).
  Future<void> startDiscovery() async {
    _keepAliveChannel.setMethodCallHandler((call) async {
      if (call.method == 'mediaKey') {
        final vk = (call.arguments as num?)?.toInt() ?? 0;
        if (vk != 0) sendKeyTap(vk);
      }
    });
    _btChannel.setMethodCallHandler((call) async {
      if (call.method == 'onData') {
        final bytes = call.arguments as Uint8List?;
        if (bytes != null && bytes.isNotEmpty) {
          _handleServerPayload(bytes);
        }
      } else if (call.method == 'onDisconnected' &&
          _mode == TransportMode.bluetooth &&
          _connected) {
        await disconnect();
      }
    });
    if (_discoverySocket != null) return;
    try {
      final sock = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        9878,
        reuseAddress: true,
      );
      sock.broadcastEnabled = true;
      _discoverySocket = sock;
      sock.listen((event) {
        if (event != RawSocketEvent.read) return;
        final dg = sock.receive();
        if (dg == null) return;
        final msg = String.fromCharCodes(dg.data).trim();
        final parts = msg.split('|');
        if (parts.length >= 6 && parts[0] == 'ROOTMOTE') {
          final ip = dg.address.address;
          _discovered[ip] = DiscoveredPc(
            name: parts[2],
            ip: ip,
            tcpPort: int.tryParse(parts[3]) ?? 9876,
            udpPort: int.tryParse(parts[4]) ?? 9877,
            pin: int.tryParse(parts[5]) ?? 0,
            lastSeen: DateTime.now(),
          );
          notifyListeners();
        }
      });
    } catch (_) {
      // Non-fatal if port 9878 is busy
    }
  }

  Future<void> openBluetoothSettings() async {
    try {
      await _btChannel.invokeMethod('openSettings');
    } catch (_) {}
  }

  Future<bool> requestCameraPermission() async {
    try {
      final ok = await _btChannel.invokeMethod<bool>('requestCamera');
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> requestNotificationPermission() async {
    try {
      await _keepAliveChannel.invokeMethod('requestNotificationPermission');
    } catch (_) {}
  }

  Future<bool> isIgnoringBatteryOptimizations() async {
    try {
      final ok = await _keepAliveChannel.invokeMethod<bool>(
        'isIgnoringBatteryOptimizations',
      );
      return ok == true;
    } catch (_) {
      return true;
    }
  }

  Future<bool> requestIgnoreBatteryOptimizations() async {
    try {
      final ok = await _keepAliveChannel.invokeMethod<bool>(
        'requestIgnoreBatteryOptimizations',
      );
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  TransportMode _mode = TransportMode.none;
  _LastTarget? _lastTarget;
  bool _userDisconnected = false;
  DateTime _lastPongAt = DateTime.now();
  int _connEpoch = 0;
  bool _connected = false;
  bool _connecting = false;
  bool _isDiscovering = false;
  final Map<String, Uint8List> _thumbs = {};
  String _serverName = '';
  String? _error;
  int _pingMs = 0;
  int _capabilities = 0;
  bool _hapticsEnabled = true;

  Timer? _pingTimer;
  final List<int> _rxBuffer = [];
  Completer<HelloAck>? _helloCompleter;
  int _nextRpcId = 1;
  final Map<int, Completer<Map<String, dynamic>>> _pendingRpc = {};

  TransportMode get mode => _mode;
  String? get connectedHost => _lastTarget?.host;
  int get connectedPin => _lastTarget?.pin ?? 0;
  bool get isConnected => _connected;
  bool get isConnecting => _connecting;
  bool get isDiscovering => _isDiscovering;
  String get serverName => _serverName;

  Uint8List? getCachedThumb(String key) {
    final safe = key.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    if (_thumbs.containsKey(safe)) return _thumbs[safe];
    try {
      final f = File('${Directory.systemTemp.path}/rm_thumb_$safe.jpg');
      if (f.existsSync()) {
        final bytes = f.readAsBytesSync();
        _thumbs[safe] = bytes;
        return bytes;
      }
    } catch (_) {}
    return null;
  }

  void saveThumb(String key, Uint8List jpeg) {
    if (jpeg.isEmpty) return;
    final safe = key.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    _thumbs[safe] = jpeg;
    try {
      File('${Directory.systemTemp.path}/rm_thumb_$safe.jpg')
          .writeAsBytes(jpeg, flush: false);
    } catch (_) {}
  }

  String get currentThumbKey =>
      _lastTarget?.deviceId ?? _lastTarget?.host ?? _serverName;
  String? get error => _error;
  static const List<String> _callsigns = [
    'Nova',
    'Vortex',
    'Kitsune',
    'Orion',
    'Phantom',
    'Blaze',
    'Zenith',
    'Cobalt',
    'Lynx',
    'Spectre',
    'Atlas',
    'Pulse',
    'Echo',
    'Apex',
    'Valkyrie',
    'Shadow',
  ];

  late String _playerName = _generateRandomCallsign();

  static String _generateRandomCallsign() {
    final rng = Random();
    final base = _callsigns[rng.nextInt(_callsigns.length)];
    final num = rng.nextInt(90) + 10;
    return '$base-$num';
  }

  String get playerName => _playerName;

  void regeneratePlayerName() {
    _playerName = _generateRandomCallsign();
    notifyListeners();
  }

  int get pingMs => _pingMs;
  bool get hasGamepad => (_capabilities & Capabilities.gamepad) != 0;
  int get playerSlot {
    final s = (_capabilities >> 4) & 0x0F;
    return s > 0 ? s : 1;
  }

  bool get hapticsEnabled => _hapticsEnabled;

  set hapticsEnabled(bool v) {
    _hapticsEnabled = v;
    notifyListeners();
  }

  /// Connect over Wi-Fi LAN (TCP control + UDP real-time)
  Future<bool> connectWifi({
    required String ip,
    required int tcpPort,
    required int udpPort,
    required int pin,
    String serverName = 'RootMote PC',
  }) async {
    _userDisconnected = false;
    _lastTarget = _LastTarget(
      mode: TransportMode.wifi,
      host: ip,
      tcpPort: tcpPort,
      udpPort: udpPort,
      pin: pin,
      serverName: serverName,
    );
    return _connectSocket(
      host: ip,
      tcpPort: tcpPort,
      udpPort: udpPort,
      pin: pin,
      mode: TransportMode.wifi,
      serverName: serverName,
    );
  }

  /// Connect over USB (requires PC server running with automatic `adb reverse`)
  Future<bool> connectUsb({int tcpPort = 9876, int pin = 0}) async {
    _userDisconnected = false;
    _lastTarget = _LastTarget(
      mode: TransportMode.usb,
      host: '127.0.0.1',
      tcpPort: tcpPort,
      udpPort: 0,
      pin: pin,
      serverName: 'PC via USB',
    );
    return _connectSocket(
      host: '127.0.0.1',
      tcpPort: tcpPort,
      udpPort: 0,
      pin: pin,
      mode: TransportMode.usb,
      serverName: 'PC via USB',
    );
  }

  Future<bool> _connectSocket({
    required String host,
    required int tcpPort,
    required int udpPort,
    required int pin,
    required TransportMode mode,
    required String serverName,
  }) async {
    await disconnect();
    final epoch = ++_connEpoch;
    _connecting = true;
    _error = null;
    notifyListeners();

    try {
      final socket = await Socket.connect(
        host,
        tcpPort,
        timeout: const Duration(seconds: 5),
      );
      if (epoch != _connEpoch) {
        socket.destroy();
        return false;
      }
      socket.setOption(SocketOption.tcpNoDelay, true);
      _tcp = socket;
      _rxBuffer.clear();

      _helloCompleter = Completer<HelloAck>();
      socket.listen(
        (chunk) {
          if (epoch == _connEpoch) _onStreamData(chunk);
        },
        onError: (e) {
          if (epoch != _connEpoch) return;
          _error = 'Erreur réseau: $e';
          disconnect();
        },
        onDone: () {
          if (epoch != _connEpoch) return;
          if (_connected) disconnect();
        },
      );

      final hello = ProtocolCodec.wrapFramed(
        ProtocolCodec.encodeHello(pin: pin, deviceName: _playerName),
      );
      socket.add(hello);
      await socket.flush();

      final ack = await _helloCompleter!.future.timeout(
        const Duration(seconds: 4),
      );

      if (!ack.isOk) {
        _error = 'Code PIN refusé par le PC';
        await disconnect();
        return false;
      }

      _capabilities = ack.capabilities;
      _mode = mode;
      _serverName = serverName;
      _connected = true;
      _connecting = false;
      _lastPongAt = DateTime.now();

      if (mode == TransportMode.wifi && ack.udpPort > 0) {
        _udpHost = InternetAddress.tryParse(host);
        _udpPort = udpPort > 0 ? udpPort : ack.udpPort;
        _udp = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      }

      _startPingLoop();
      requestNotificationPermission();
      _keepAliveChannel.invokeMethod('start', {'name': serverName}).catchError((_) {});
      notifyListeners();
      return true;
    } catch (e) {
      if (mode == TransportMode.usb) {
        _error = 'Tunnel USB introuvable : vérifiez le câble et acceptez « Autoriser le débogage USB » sur votre téléphone.';
      } else {
        _error =
            'Connexion Wi-Fi impossible ($host:$tcpPort) : vérifiez le même Wi-Fi et le pare-feu Windows.';
      }
      _connecting = false;
      await disconnect();
      return false;
    }
  }

  /// List paired Bluetooth devices from Android native adapter
  Future<List<BluetoothDeviceInfo>> getPairedBluetoothDevices() async {
    try {
      final List<dynamic>? raw = await _btChannel.invokeMethod('getPaired');
      if (raw == null) return [];
      return raw
          .map(
            (e) => BluetoothDeviceInfo(
              name: (e['name'] ?? 'Appareil').toString(),
              address: (e['address'] ?? '').toString(),
            ),
          )
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Connect over Bluetooth RFCOMM channel 4
  Future<bool> connectBluetooth({
    required String address,
    required String name,
    int pin = 0,
  }) async {
    _userDisconnected = false;
    _lastTarget = _LastTarget(
      mode: TransportMode.bluetooth,
      btAddress: address,
      serverName: name,
      pin: pin,
    );
    await disconnect();
    _connecting = true;
    _error = null;
    notifyListeners();

    try {
      final ok = await _btChannel.invokeMethod<bool>('connect', {
        'address': address,
        'channel': 4,
      });
      if (ok != true) {
        _error = 'Échec connexion Bluetooth RFCOMM';
        _connecting = false;
        notifyListeners();
        return false;
      }

      _helloCompleter = Completer<HelloAck>();
      final hello = ProtocolCodec.wrapFramed(
        ProtocolCodec.encodeHello(pin: pin, deviceName: _playerName),
      );
      final sent = await _btChannel.invokeMethod<bool>('send', {
        'bytes': hello,
      });
      if (sent != true) {
        _error = 'Impossible d’envoyer le handshake Bluetooth';
        _connecting = false;
        await disconnect();
        return false;
      }

      final ack = await _helloCompleter!.future.timeout(
        const Duration(seconds: 10),
      );
      if (ack.status != 0) {
        _error = 'PIN Bluetooth refusé par le PC';
        _connecting = false;
        await disconnect();
        return false;
      }

      _mode = TransportMode.bluetooth;
      _serverName = name;
      _connected = true;
      _connecting = false;
      _lastPongAt = DateTime.now();
      _capabilities = ack.capabilities;
      _startPingLoop();
      requestNotificationPermission();
      _keepAliveChannel
          .invokeMethod('start', {'name': name})
          .catchError((_) {});
      notifyListeners();
      return true;
    } on TimeoutException {
      _error =
          'Réponse Bluetooth trop lente : vérifiez que RootMote est lancé et appairé sur le PC.';
      _connecting = false;
      await disconnect();
      return false;
    } catch (e) {
      _error = 'Bluetooth indisponible: $e';
      _connecting = false;
      await disconnect();
      return false;
    }
  }

  String _wsBaseFromHttp(String cloudUrl) {
    final base = cloudUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (base.startsWith('https://')) {
      return base.replaceFirst('https://', 'wss://');
    }
    if (base.startsWith('http://')) {
      return base.replaceFirst('http://', 'ws://');
    }
    return base;
  }

  /// Connect over Internet through the user's RootMote Cloud Relay (4G/5G/remote Wi-Fi).
  Future<bool> connectInternet({
    required String cloudUrl,
    required String jwtToken,
    required String deviceId,
    required String serverName,
  }) async {
    _userDisconnected = false;
    _lastTarget = _LastTarget(
      mode: TransportMode.internet,
      cloudUrl: cloudUrl,
      jwtToken: jwtToken,
      deviceId: deviceId,
      serverName: serverName,
    );
    final wsBase = _wsBaseFromHttp(cloudUrl);
    final uri = Uri.parse('$wsBase/ws/client/$deviceId?token=$jwtToken');
    return _connectWebSocketTunnel(uri: uri, serverName: serverName);
  }

  /// Connect to another user's PC over Internet using optional target (PC ID/Email) and 4-digit code (default 0000 or empty if no code).
  Future<bool> connectCloudGuest({
    required String cloudUrl,
    required String target,
    required String pin,
  }) async {
    _userDisconnected = false;
    await disconnect();
    _connecting = true;
    _error = null;
    notifyListeners();

    try {
      final base = cloudUrl.trim().replaceAll(RegExp(r'/+$'), '');
      final checkUri = Uri.parse('$base/api/guest/check').replace(
        queryParameters: {'target': target.trim(), 'pin': pin.trim()},
      );
      final httpClient = HttpClient()
        ..connectionTimeout = const Duration(seconds: 6);
      final req = await httpClient.getUrl(checkUri);
      final resp = await req.close().timeout(const Duration(seconds: 6));
      final body = await utf8.decodeStream(resp);
      httpClient.close(force: true);
      final decoded = jsonDecode(body) as Map<String, dynamic>;
      if (resp.statusCode != 200 || decoded['ok'] != true) {
        _error = (decoded['error'] ?? 'Impossible de rejoindre ce PC.')
            .toString();
        _connecting = false;
        notifyListeners();
        return false;
      }

      final pcName = (decoded['pc_name'] ?? 'PC distant').toString();
      final devId = (decoded['device_id'] ?? target).toString();
      _lastTarget = _LastTarget(
        mode: TransportMode.internet,
        cloudUrl: cloudUrl,
        deviceId: devId,
        serverName: pcName,
        guestTarget: target.trim(),
        guestPin: pin.trim(),
      );

      final wsBase = _wsBaseFromHttp(cloudUrl);
      final wsUri = Uri.parse('$wsBase/ws/guest').replace(
        queryParameters: {'target': devId, 'pin': pin.trim()},
      );
      return await _connectWebSocketTunnel(uri: wsUri, serverName: pcName);
    } catch (e) {
      _error = 'Connexion Internet impossible : vérifiez le code ou l’ID du PC.';
      _connecting = false;
      notifyListeners();
      return false;
    }
  }

  Future<bool> _connectWebSocketTunnel({
    required Uri uri,
    required String serverName,
  }) async {
    await disconnect();
    final epoch = ++_connEpoch;
    _connecting = true;
    _error = null;
    notifyListeners();

    for (int attempt = 1; attempt <= 2; attempt++) {
      try {
        final ch = WebSocketChannel.connect(uri);
        await ch.ready.timeout(const Duration(seconds: 6));
        if (epoch != _connEpoch) {
          await ch.sink.close();
          return false;
        }

        _ws = ch;
        _rxBuffer.clear();
        _helloCompleter = Completer<HelloAck>();

        ch.stream.listen(
          (data) {
            if (epoch == _connEpoch && data is List<int>) {
              _onStreamData(Uint8List.fromList(data));
            }
          },
          onError: (e) {
            if (epoch != _connEpoch) return;
            _error = 'Tunnel Internet interrompu : $e';
            disconnect();
          },
          onDone: () {
            if (epoch != _connEpoch) return;
            if (_connected) disconnect();
          },
        );

        final hello = ProtocolCodec.wrapFramed(
          ProtocolCodec.encodeHello(pin: 0, deviceName: _playerName),
        );
        ch.sink.add(hello);

        final ack = await _helloCompleter!.future.timeout(
          const Duration(seconds: 5),
        );

        _capabilities = ack.capabilities;
        _mode = TransportMode.internet;
        _serverName = serverName;
        _connected = true;
        _connecting = false;
        _lastPongAt = DateTime.now();
        _startPingLoop();
        _keepAliveChannel.invokeMethod('start', {'name': serverName}).catchError((_) {});
        notifyListeners();
        return true;
      } catch (e) {
        if (attempt < 2 && epoch == _connEpoch) {
          await _ws?.sink.close().catchError((_) {});
          _ws = null;
          await Future.delayed(const Duration(milliseconds: 550));
          continue;
        }
        _error = 'Connexion Internet impossible : vérifiez que le PC est en ligne sur le relais.';
        _connecting = false;
        await disconnect();
        return false;
      }
    }
    return false;
  }

  bool get canAutoReconnect => !_userDisconnected && _lastTarget != null;

  /// Automatically restores the last PC connection after phone sleep or app switching.
  Future<bool> reconnectIfNeeded() async {
    if (_userDisconnected || _lastTarget == null || _connecting) return false;
    final stale =
        _connected &&
        _mode != TransportMode.bluetooth &&
        DateTime.now().difference(_lastPongAt).inSeconds > 8;
    if (_connected && !stale) {
      // Send immediate keep-alive ping to verify socket health
      _sendReliable(
        ProtocolCodec.encodePing(DateTime.now().microsecondsSinceEpoch),
      );
      return true;
    }
    final t = _lastTarget!;
    switch (t.mode) {
      case TransportMode.wifi:
        return connectWifi(
          ip: t.host!,
          tcpPort: t.tcpPort,
          udpPort: t.udpPort,
          pin: t.pin,
          serverName: t.serverName,
        );
      case TransportMode.usb:
        return connectUsb(tcpPort: t.tcpPort, pin: t.pin);
      case TransportMode.bluetooth:
        return connectBluetooth(
          address: t.btAddress!,
          name: t.serverName,
          pin: t.pin,
        );
      case TransportMode.internet:
        if (t.guestTarget != null) {
          return connectCloudGuest(
            cloudUrl: t.cloudUrl!,
            target: t.guestTarget!,
            pin: t.guestPin ?? '',
          );
        }
        return connectInternet(
          cloudUrl: t.cloudUrl!,
          jwtToken: t.jwtToken!,
          deviceId: t.deviceId!,
          serverName: t.serverName,
        );
      case TransportMode.none:
        return false;
    }
  }

  Future<void> disconnect({bool userInitiated = false}) async {
    _connEpoch++;
    if (userInitiated) {
      _userDisconnected = true;
      _lastTarget = null;
      _keepAliveChannel.invokeMethod('stop').catchError((_) {});
    }
    _pingTimer?.cancel();
    _pingTimer = null;
    _tcp?.destroy();
    _tcp = null;
    try {
      await _ws?.sink.close().timeout(const Duration(milliseconds: 400));
    } catch (_) {}
    _ws = null;
    _udp?.close();
    _udp = null;
    if (_mode == TransportMode.bluetooth) {
      try {
        await _btChannel.invokeMethod('disconnect');
      } catch (_) {}
    }
    _rxBuffer.clear();
    if (_helloCompleter != null && !_helloCompleter!.isCompleted) {
      _helloCompleter!.completeError('Déconnecté');
    }
    _helloCompleter = null;
    for (final c in _pendingRpc.values) {
      if (!c.isCompleted) {
        c.complete({'ok': false, 'error': 'Connexion fermée'});
      }
    }
    _pendingRpc.clear();
    _connected = false;
    _connecting = false;
    _mode = TransportMode.none;
    _pingMs = 0;
    notifyListeners();
  }

  void _onStreamData(Uint8List chunk) {
    _rxBuffer.addAll(chunk);
    while (_rxBuffer.length >= 2) {
      final len = _rxBuffer[0] | (_rxBuffer[1] << 8);
      if (_rxBuffer.length < 2 + len) break;
      final payload = Uint8List.fromList(_rxBuffer.sublist(2, 2 + len));
      _rxBuffer.removeRange(0, 2 + len);
      _handleServerPayload(payload);
    }
  }

  void _handleServerPayload(Uint8List payload) {
    final decoded = ProtocolCodec.decodeServerMessage(payload);
    if (decoded is HelloAck) {
      if (_helloCompleter != null && !_helloCompleter!.isCompleted) {
        _helloCompleter!.complete(decoded);
      }
    } else if (decoded is int) {
      _lastPongAt = DateTime.now();
      final nowUs = DateTime.now().microsecondsSinceEpoch;
      final rtt = ((nowUs - decoded) / 1000).round();
      if (rtt >= 0 && rtt < 5000) {
        _pingMs = rtt;
        notifyListeners();
      }
    } else if (decoded is RumbleEvent) {
      if (_hapticsEnabled) {
        _triggerRumble(decoded);
      }
    } else if (decoded is RpcResponse) {
      final comp = _pendingRpc.remove(decoded.reqId);
      if (comp != null && !comp.isCompleted) {
        try {
          final parsed = jsonDecode(decoded.json) as Map<String, dynamic>;
          comp.complete(parsed);
        } catch (e) {
          comp.complete({'ok': false, 'error': 'Réponse RPC invalide: $e'});
        }
      }
    }
  }

  void _triggerRumble(RumbleEvent ev) {
    final intensity = ev.largeMotor > ev.smallMotor
        ? ev.largeMotor
        : ev.smallMotor;
    if (intensity == 0) return;
    _hapticChannel
        .invokeMethod('vibrate', {
          'durationMs': ev.durationMs.clamp(15, 1000),
          'amplitude': intensity.clamp(1, 255),
        })
        .catchError((_) {
          HapticFeedback.mediumImpact();
        });
  }

  void _startPingLoop() {
    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (!_connected || (_tcp == null && _ws == null)) return;
      final ts = DateTime.now().microsecondsSinceEpoch;
      _sendReliable(ProtocolCodec.encodePing(ts));
    });
  }

  void _sendReliable(Uint8List payload) {
    if (!_connected) return;
    final framed = ProtocolCodec.wrapFramed(payload);
    if (_mode == TransportMode.bluetooth) {
      _btChannel.invokeMethod('send', {'bytes': framed});
    } else if (_mode == TransportMode.internet) {
      _ws?.sink.add(framed);
    } else {
      _tcp?.add(framed);
    }
  }

  void _sendRealtime(Uint8List payload) {
    if (!_connected) return;
    if (_mode == TransportMode.wifi && _udp != null && _udpHost != null) {
      _udp!.send(payload, _udpHost!, _udpPort);
    } else {
      _sendReliable(payload);
    }
  }

  // --- Public Input API ---

  void sendMouseMove(int dx, int dy) {
    if (dx == 0 && dy == 0) return;
    _sendRealtime(ProtocolCodec.encodeMouseMove(dx, dy));
  }

  void sendMouseButton(MouseBtn btn, bool pressed) {
    _sendReliable(ProtocolCodec.encodeMouseButton(btn, pressed));
  }

  void sendMouseScroll(int dx, int dy) {
    _sendRealtime(ProtocolCodec.encodeMouseScroll(dx, dy));
  }

  void sendKeyEvent(int keyCode, bool pressed) {
    _sendReliable(ProtocolCodec.encodeKeyEvent(keyCode, pressed));
  }

  void sendKeyTap(int keyCode) {
    sendKeyEvent(keyCode, true);
    sendKeyEvent(keyCode, false);
  }

  void sendText(String text) {
    if (text.isEmpty) return;
    _sendReliable(ProtocolCodec.encodeTextInput(text));
  }

  void sendGamepad(GamepadState state) {
    _sendRealtime(state.encodeDatagram());
  }

  void sendGyro(int gx, int gy, int gz, GyroMode mode) {
    _sendRealtime(ProtocolCodec.encodeGyroDelta(gx, gy, gz, mode));
  }

  /// Sends a structured RPC command to the connected PC and awaits its JSON response.
  Future<Map<String, dynamic>> callRpc(
    Map<String, dynamic> request, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    if (!_connected) {
      return {'ok': false, 'error': 'Aucun PC connecté.'};
    }
    final id = _nextRpcId++;
    final comp = Completer<Map<String, dynamic>>();
    _pendingRpc[id] = comp;
    _sendReliable(ProtocolCodec.encodeRpcReq(id, jsonEncode(request)));
    try {
      return await comp.future.timeout(timeout);
    } on TimeoutException {
      _pendingRpc.remove(id);
      return {
        'ok': false,
        'error': 'Délai dépassé : vérifiez que le serveur PC est à jour.',
      };
    }
  }
}
