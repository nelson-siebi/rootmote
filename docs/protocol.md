# RootMote Binary Protocol (v1)

All multi-byte integers are **little-endian**.

## Framing

- **Stream transports (TCP, USB ADB reverse, Bluetooth RFCOMM)**:
  `[u16 length][u8 msg_type][payload...]`
  where `length = 1 + payload.len()`.
- **Datagram transport (UDP)**:
  `[u8 msg_type][payload...]` (one packet per UDP datagram).

## Message Types

| ID | Name | Direction | Payload Layout |
|---|---|---|---|
| `0x01` | `Hello` | Client → Server | `[u8 proto_version=1][u32 pin][u8 name_len][utf8 device_name]` |
| `0x02` | `HelloAck` | Server → Client | `[u8 status (0=OK, 1=BadPin)][u16 udp_port][u8 capabilities]` |
| `0x03` | `Ping` | Bidirectional | `[u64 timestamp_us]` |
| `0x04` | `Pong` | Bidirectional | `[u64 timestamp_us]` |
| `0x10` | `MouseMove` | Client → Server | `[i16 dx][i16 dy]` |
| `0x11` | `MouseButton` | Client → Server | `[u8 button (0=L,1=R,2=M)][u8 pressed (0/1)]` |
| `0x12` | `MouseScroll` | Client → Server | `[i16 dx][i16 dy]` |
| `0x20` | `KeyEvent` | Client → Server | `[u16 key_code][u8 pressed (0/1)]` |
| `0x21` | `TextInput` | Client → Server | `[u16 utf8_len][utf8 text]` |
| `0x30` | `GamepadState` | Client → Server | `[u16 buttons][u8 lt][u8 rt][i16 lx][i16 ly][i16 rx][i16 ry]` (12 bytes) |
| `0x31` | `GyroDelta` | Client → Server | `[i16 gx][i16 gy][i16 gz][u8 mode (0=Mouse,1=RightStick)]` (7 bytes) |
| `0x40` | `Rumble` | Server → Client | `[u8 large_motor][u8 small_motor][u16 duration_ms]` (4 bytes) |

### Capabilities Bitmask (`HelloAck`)
- `0x01`: Mouse & Keyboard active
- `0x02`: Virtual Gamepad active (ViGEmBus / uinput)
- `0x04`: Rumble feedback supported

### Gamepad Buttons Bitmask (`u16`)
| Bit | Button |
|---|---|
| `0` | A / Cross |
| `1` | B / Circle |
| `2` | X / Square |
| `3` | Y / Triangle |
| `4` | LB / L1 |
| `5` | RB / R1 |
| `6` | Back / Select |
| `7` | Start |
| `8` | Guide / Home |
| `9` | LS (Left Stick Press) |
| `10` | RS (Right Stick Press) |
| `11` | D-Pad Up |
| `12` | D-Pad Down |
| `13` | D-Pad Left |
| `14` | D-Pad Right |

### QR Code Pairing URI
```text
rootmote://connect?ip=192.168.1.42&tcp=9876&udp=9877&pin=482910&name=MyPC
```
