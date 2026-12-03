import 'dart:convert';
import 'dart:typed_data';

const int kProtocolVersion = 1;

class MsgType {
  static const int hello = 0x01;
  static const int helloAck = 0x02;
  static const int ping = 0x03;
  static const int pong = 0x04;

  static const int mouseMove = 0x10;
  static const int mouseButton = 0x11;
  static const int mouseScroll = 0x12;

  static const int keyEvent = 0x20;
  static const int textInput = 0x21;

  static const int gamepadState = 0x30;
  static const int gyroDelta = 0x31;

  static const int rumble = 0x40;

  static const int rpcReq = 0x50;
  static const int rpcRes = 0x51;
}

class Capabilities {
  static const int mouseKb = 0x01;
  static const int gamepad = 0x02;
  static const int rumble = 0x04;
}

class GamepadBtn {
  static const int a = 1 << 0;
  static const int b = 1 << 1;
  static const int x = 1 << 2;
  static const int y = 1 << 3;
  static const int lb = 1 << 4;
  static const int rb = 1 << 5;
  static const int back = 1 << 6;
  static const int start = 1 << 7;
  static const int guide = 1 << 8;
  static const int ls = 1 << 9;
  static const int rs = 1 << 10;
  static const int dpadUp = 1 << 11;
  static const int dpadDown = 1 << 12;
  static const int dpadLeft = 1 << 13;
  static const int dpadRight = 1 << 14;
}

enum MouseBtn { left, right, middle }

enum GyroMode { mouse, rightStick }

class GamepadState {
  int buttons;
  int lt;
  int rt;
  int lx;
  int ly;
  int rx;
  int ry;

  GamepadState({
    this.buttons = 0,
    this.lt = 0,
    this.rt = 0,
    this.lx = 0,
    this.ly = 0,
    this.rx = 0,
    this.ry = 0,
  });

  Uint8List encodeDatagram() {
    final bd = ByteData(13);
    bd.setUint8(0, MsgType.gamepadState);
    bd.setUint16(1, buttons & 0xFFFF, Endian.little);
    bd.setUint8(3, lt.clamp(0, 255));
    bd.setUint8(4, rt.clamp(0, 255));
    bd.setInt16(5, lx.clamp(-32768, 32767), Endian.little);
    bd.setInt16(7, ly.clamp(-32768, 32767), Endian.little);
    bd.setInt16(9, rx.clamp(-32768, 32767), Endian.little);
    bd.setInt16(11, ry.clamp(-32768, 32767), Endian.little);
    return bd.buffer.asUint8List();
  }
}

class HelloAck {
  final int status;
  final int udpPort;
  final int capabilities;

  const HelloAck({
    required this.status,
    required this.udpPort,
    required this.capabilities,
  });

  bool get isOk => status == 0;
  bool get hasGamepad => (capabilities & Capabilities.gamepad) != 0;
  bool get hasRumble => (capabilities & Capabilities.rumble) != 0;
}

class RumbleEvent {
  final int largeMotor;
  final int smallMotor;
  final int durationMs;

  const RumbleEvent({
    required this.largeMotor,
    required this.smallMotor,
    required this.durationMs,
  });
}

class RpcResponse {
  final int reqId;
  final String json;

  const RpcResponse({required this.reqId, required this.json});
}

class PairingUri {
  final String ip;
  final int tcpPort;
  final int udpPort;
  final int pin;
  final String name;

  const PairingUri({
    required this.ip,
    required this.tcpPort,
    required this.udpPort,
    required this.pin,
    required this.name,
  });

  static PairingUri? parse(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.scheme != 'rootmote' || uri.host != 'connect') {
      return null;
    }
    final ip = uri.queryParameters['ip'];
    final pin = int.tryParse(uri.queryParameters['pin'] ?? '');
    if (ip == null || ip.isEmpty || pin == null) return null;
    return PairingUri(
      ip: ip,
      tcpPort: int.tryParse(uri.queryParameters['tcp'] ?? '') ?? 9876,
      udpPort: int.tryParse(uri.queryParameters['udp'] ?? '') ?? 9877,
      pin: pin,
      name: (uri.queryParameters['name'] ?? 'RootMote PC').replaceAll('_', ' '),
    );
  }
}

class ProtocolCodec {
  static Uint8List wrapFramed(Uint8List payload) {
    final out = Uint8List(2 + payload.length);
    final bd = ByteData.sublistView(out);
    bd.setUint16(0, payload.length, Endian.little);
    out.setRange(2, out.length, payload);
    return out;
  }

  static Uint8List encodeHello({required int pin, required String deviceName}) {
    final nameBytes = utf8.encode(deviceName);
    final len = nameBytes.length > 255 ? 255 : nameBytes.length;
    final out = Uint8List(7 + len);
    final bd = ByteData.sublistView(out);
    bd.setUint8(0, MsgType.hello);
    bd.setUint8(1, kProtocolVersion);
    bd.setUint32(2, pin, Endian.little);
    bd.setUint8(6, len);
    out.setRange(7, 7 + len, nameBytes.sublist(0, len));
    return out;
  }

  static Uint8List encodePing(int timestampUs) {
    final bd = ByteData(9);
    bd.setUint8(0, MsgType.ping);
    bd.setUint64(1, timestampUs, Endian.little);
    return bd.buffer.asUint8List();
  }

  static Uint8List encodeMouseMove(int dx, int dy) {
    final bd = ByteData(5);
    bd.setUint8(0, MsgType.mouseMove);
    bd.setInt16(1, dx.clamp(-32768, 32767), Endian.little);
    bd.setInt16(3, dy.clamp(-32768, 32767), Endian.little);
    return bd.buffer.asUint8List();
  }

  static Uint8List encodeMouseButton(MouseBtn btn, bool pressed) {
    return Uint8List.fromList([
      MsgType.mouseButton,
      btn.index,
      pressed ? 1 : 0,
    ]);
  }

  static Uint8List encodeMouseScroll(int dx, int dy) {
    final bd = ByteData(5);
    bd.setUint8(0, MsgType.mouseScroll);
    bd.setInt16(1, dx.clamp(-32768, 32767), Endian.little);
    bd.setInt16(3, dy.clamp(-32768, 32767), Endian.little);
    return bd.buffer.asUint8List();
  }

  static Uint8List encodeKeyEvent(int keyCode, bool pressed) {
    final bd = ByteData(4);
    bd.setUint8(0, MsgType.keyEvent);
    bd.setUint16(1, keyCode & 0xFFFF, Endian.little);
    bd.setUint8(3, pressed ? 1 : 0);
    return bd.buffer.asUint8List();
  }

  static Uint8List encodeTextInput(String text) {
    final bytes = utf8.encode(text);
    final out = Uint8List(3 + bytes.length);
    final bd = ByteData.sublistView(out);
    bd.setUint8(0, MsgType.textInput);
    bd.setUint16(1, bytes.length, Endian.little);
    out.setRange(3, out.length, bytes);
    return out;
  }

  static Uint8List encodeGyroDelta(int gx, int gy, int gz, GyroMode mode) {
    final bd = ByteData(8);
    bd.setUint8(0, MsgType.gyroDelta);
    bd.setInt16(1, gx.clamp(-32768, 32767), Endian.little);
    bd.setInt16(3, gy.clamp(-32768, 32767), Endian.little);
    bd.setInt16(5, gz.clamp(-32768, 32767), Endian.little);
    bd.setUint8(7, mode.index);
    return bd.buffer.asUint8List();
  }

  static Uint8List encodeRpcReq(int reqId, String json) {
    final bytes = utf8.encode(json);
    final out = Uint8List(9 + bytes.length);
    final bd = ByteData.sublistView(out);
    bd.setUint8(0, MsgType.rpcReq);
    bd.setUint32(1, reqId, Endian.little);
    bd.setUint32(5, bytes.length, Endian.little);
    out.setRange(9, out.length, bytes);
    return out;
  }

  static Object? decodeServerMessage(Uint8List payload) {
    if (payload.isEmpty) return null;
    final bd = ByteData.sublistView(payload);
    final type = bd.getUint8(0);
    switch (type) {
      case MsgType.helloAck:
        if (payload.length < 5) return null;
        return HelloAck(
          status: bd.getUint8(1),
          udpPort: bd.getUint16(2, Endian.little),
          capabilities: bd.getUint8(4),
        );
      case MsgType.pong:
        if (payload.length < 9) return null;
        return bd.getUint64(1, Endian.little);
      case MsgType.rumble:
        if (payload.length < 5) return null;
        return RumbleEvent(
          largeMotor: bd.getUint8(1),
          smallMotor: bd.getUint8(2),
          durationMs: bd.getUint16(3, Endian.little),
        );
      case MsgType.rpcRes:
        if (payload.length < 9) return null;
        final reqId = bd.getUint32(1, Endian.little);
        final len = bd.getUint32(5, Endian.little);
        if (payload.length < 9 + len) return null;
        final jsonStr = utf8.decode(
          payload.sublist(9, 9 + len),
          allowMalformed: true,
        );
        return RpcResponse(reqId: reqId, json: jsonStr);
      default:
        return null;
    }
  }
}
