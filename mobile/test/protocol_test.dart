import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:rootmote_mobile/core/protocol.dart';

void main() {
  test('PairingUri parses valid QR code', () {
    final uri = PairingUri.parse(
      'rootmote://connect?ip=192.168.1.42&tcp=9876&udp=9877&pin=482910&name=My_PC',
    );
    expect(uri, isNotNull);
    expect(uri!.ip, '192.168.1.42');
    expect(uri.tcpPort, 9876);
    expect(uri.udpPort, 9877);
    expect(uri.pin, 482910);
    expect(uri.name, 'My PC');
  });

  test('GamepadState binary encoding matches server protocol layout (13 bytes)', () {
    final st = GamepadState(
      buttons: GamepadBtn.a | GamepadBtn.rb,
      lt: 120,
      rt: 255,
      lx: -1000,
      ly: 2000,
      rx: 3000,
      ry: -4000,
    );
    final bytes = st.encodeDatagram();
    expect(bytes.length, 13);
    expect(bytes[0], MsgType.gamepadState);

    final bd = ByteData.sublistView(bytes);
    expect(bd.getUint16(1, Endian.little), GamepadBtn.a | GamepadBtn.rb);
    expect(bd.getUint8(3), 120);
    expect(bd.getUint8(4), 255);
    expect(bd.getInt16(5, Endian.little), -1000);
    expect(bd.getInt16(7, Endian.little), 2000);
    expect(bd.getInt16(9, Endian.little), 3000);
    expect(bd.getInt16(11, Endian.little), -4000);
  });

  test('Decode HelloAck and Rumble server messages', () {
    final ackBytes = Uint8List.fromList([
      MsgType.helloAck,
      0,
      0x95, 0x26, // 9877 LE
      Capabilities.mouseKb | Capabilities.gamepad | Capabilities.rumble,
    ]);
    final ack = ProtocolCodec.decodeServerMessage(ackBytes) as HelloAck;
    expect(ack.isOk, isTrue);
    expect(ack.udpPort, 9877);
    expect(ack.hasGamepad, isTrue);
    expect(ack.hasRumble, isTrue);

    final rumbleBytes = Uint8List.fromList([
      MsgType.rumble,
      200,
      100,
      0xFA, 0x00, // 250 ms LE
    ]);
    final rumble = ProtocolCodec.decodeServerMessage(rumbleBytes) as RumbleEvent;
    expect(rumble.largeMotor, 200);
    expect(rumble.smallMotor, 100);
    expect(rumble.durationMs, 250);
  });
}
