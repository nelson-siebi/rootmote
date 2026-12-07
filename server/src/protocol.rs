use anyhow::{anyhow, bail, Result};
use bytes::{Buf, BufMut, BytesMut};

pub const PROTOCOL_VERSION: u8 = 1;

// Message type IDs
pub const MSG_HELLO: u8 = 0x01;
pub const MSG_HELLO_ACK: u8 = 0x02;
pub const MSG_PING: u8 = 0x03;
pub const MSG_PONG: u8 = 0x04;

pub const MSG_MOUSE_MOVE: u8 = 0x10;
pub const MSG_MOUSE_BUTTON: u8 = 0x11;
pub const MSG_MOUSE_SCROLL: u8 = 0x12;

pub const MSG_KEY_EVENT: u8 = 0x20;
pub const MSG_TEXT_INPUT: u8 = 0x21;

pub const MSG_GAMEPAD_STATE: u8 = 0x30;
pub const MSG_GYRO_DELTA: u8 = 0x31;

pub const MSG_RUMBLE: u8 = 0x40;

pub const MSG_RPC_REQ: u8 = 0x50;
pub const MSG_RPC_RES: u8 = 0x51;

// Capabilities bitmask in HelloAck
pub const CAP_MOUSE_KB: u8 = 0x01;
pub const CAP_GAMEPAD: u8 = 0x02;
pub const CAP_RUMBLE: u8 = 0x04;

// Gamepad button bitmask
pub mod gamepad_btn {
    pub const A: u16 = 1 << 0;
    pub const B: u16 = 1 << 1;
    pub const X: u16 = 1 << 2;
    pub const Y: u16 = 1 << 3;
    pub const LB: u16 = 1 << 4;
    pub const RB: u16 = 1 << 5;
    pub const BACK: u16 = 1 << 6;
    pub const START: u16 = 1 << 7;
    pub const GUIDE: u16 = 1 << 8;
    pub const LS: u16 = 1 << 9;
    pub const RS: u16 = 1 << 10;
    pub const DPAD_UP: u16 = 1 << 11;
    pub const DPAD_DOWN: u16 = 1 << 12;
    pub const DPAD_LEFT: u16 = 1 << 13;
    pub const DPAD_RIGHT: u16 = 1 << 14;
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum MouseButton {
    Left = 0,
    Right = 1,
    Middle = 2,
}

impl TryFrom<u8> for MouseButton {
    type Error = anyhow::Error;
    fn try_from(v: u8) -> Result<Self> {
        match v {
            0 => Ok(Self::Left),
            1 => Ok(Self::Right),
            2 => Ok(Self::Middle),
            _ => bail!("Unknown mouse button: {v}"),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum GyroMode {
    Mouse = 0,
    RightStick = 1,
}

impl TryFrom<u8> for GyroMode {
    type Error = anyhow::Error;
    fn try_from(v: u8) -> Result<Self> {
        match v {
            0 => Ok(Self::Mouse),
            1 => Ok(Self::RightStick),
            _ => bail!("Unknown gyro mode: {v}"),
        }
    }
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct GamepadState {
    pub buttons: u16,
    pub lt: u8,
    pub rt: u8,
    pub lx: i16,
    pub ly: i16,
    pub rx: i16,
    pub ry: i16,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct RumbleEvent {
    pub large_motor: u8,
    pub small_motor: u8,
    pub duration_ms: u16,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Message {
    Hello {
        proto_version: u8,
        pin: u32,
        device_name: String,
    },
    HelloAck {
        status: u8,
        udp_port: u16,
        capabilities: u8,
    },
    Ping(u64),
    Pong(u64),
    MouseMove {
        dx: i16,
        dy: i16,
    },
    MouseButton {
        button: MouseButton,
        pressed: bool,
    },
    MouseScroll {
        dx: i16,
        dy: i16,
    },
    KeyEvent {
        key_code: u16,
        pressed: bool,
    },
    TextInput(String),
    GamepadState(GamepadState),
    GyroDelta {
        gx: i16,
        gy: i16,
        gz: i16,
        mode: GyroMode,
    },
    Rumble(RumbleEvent),
    RpcReq {
        req_id: u32,
        json: String,
    },
    RpcRes {
        req_id: u32,
        json: String,
    },
}

impl Message {
    /// Encode message payload (starting with `msg_type` byte) without stream length prefix.
    pub fn encode_datagram(&self, out: &mut BytesMut) {
        match self {
            Message::Hello {
                proto_version,
                pin,
                device_name,
            } => {
                let name_bytes = device_name.as_bytes();
                let len = name_bytes.len().min(255);
                out.put_u8(MSG_HELLO);
                out.put_u8(*proto_version);
                out.put_u32_le(*pin);
                out.put_u8(len as u8);
                out.put_slice(&name_bytes[..len]);
            }
            Message::HelloAck {
                status,
                udp_port,
                capabilities,
            } => {
                out.put_u8(MSG_HELLO_ACK);
                out.put_u8(*status);
                out.put_u16_le(*udp_port);
                out.put_u8(*capabilities);
            }
            Message::Ping(ts) => {
                out.put_u8(MSG_PING);
                out.put_u64_le(*ts);
            }
            Message::Pong(ts) => {
                out.put_u8(MSG_PONG);
                out.put_u64_le(*ts);
            }
            Message::MouseMove { dx, dy } => {
                out.put_u8(MSG_MOUSE_MOVE);
                out.put_i16_le(*dx);
                out.put_i16_le(*dy);
            }
            Message::MouseButton { button, pressed } => {
                out.put_u8(MSG_MOUSE_BUTTON);
                out.put_u8(button.clone() as u8);
                out.put_u8(if *pressed { 1 } else { 0 });
            }
            Message::MouseScroll { dx, dy } => {
                out.put_u8(MSG_MOUSE_SCROLL);
                out.put_i16_le(*dx);
                out.put_i16_le(*dy);
            }
            Message::KeyEvent { key_code, pressed } => {
                out.put_u8(MSG_KEY_EVENT);
                out.put_u16_le(*key_code);
                out.put_u8(if *pressed { 1 } else { 0 });
            }
            Message::TextInput(text) => {
                let bytes = text.as_bytes();
                let len = bytes.len().min(u16::MAX as usize);
                out.put_u8(MSG_TEXT_INPUT);
                out.put_u16_le(len as u16);
                out.put_slice(&bytes[..len]);
            }
            Message::GamepadState(gp) => {
                out.put_u8(MSG_GAMEPAD_STATE);
                out.put_u16_le(gp.buttons);
                out.put_u8(gp.lt);
                out.put_u8(gp.rt);
                out.put_i16_le(gp.lx);
                out.put_i16_le(gp.ly);
                out.put_i16_le(gp.rx);
                out.put_i16_le(gp.ry);
            }
            Message::GyroDelta { gx, gy, gz, mode } => {
                out.put_u8(MSG_GYRO_DELTA);
                out.put_i16_le(*gx);
                out.put_i16_le(*gy);
                out.put_i16_le(*gz);
                out.put_u8(*mode as u8);
            }
            Message::Rumble(r) => {
                out.put_u8(MSG_RUMBLE);
                out.put_u8(r.large_motor);
                out.put_u8(r.small_motor);
                out.put_u16_le(r.duration_ms);
            }
            Message::RpcReq { req_id, json } => {
                let bytes = json.as_bytes();
                out.put_u8(MSG_RPC_REQ);
                out.put_u32_le(*req_id);
                out.put_u32_le(bytes.len() as u32);
                out.put_slice(bytes);
            }
            Message::RpcRes { req_id, json } => {
                let bytes = json.as_bytes();
                out.put_u8(MSG_RPC_RES);
                out.put_u32_le(*req_id);
                out.put_u32_le(bytes.len() as u32);
                out.put_slice(bytes);
            }
        }
    }

    /// Encode with `[u16 le length]` prefix for stream transports (TCP, USB, Bluetooth RFCOMM).
    pub fn encode_framed(&self) -> BytesMut {
        let mut payload = BytesMut::with_capacity(32);
        self.encode_datagram(&mut payload);
        if payload.len() > u16::MAX as usize {
            if let Message::RpcRes { req_id, .. } = self {
                payload.clear();
                let fallback = Message::RpcRes {
                    req_id: *req_id,
                    json: r#"{"ok":false,"error":"Réponse trop volumineuse pour le transport"}"#
                        .to_string(),
                };
                fallback.encode_datagram(&mut payload);
            } else {
                payload.truncate(u16::MAX as usize);
            }
        }
        let mut frame = BytesMut::with_capacity(2 + payload.len());
        frame.put_u16_le(payload.len() as u16);
        frame.put_slice(&payload);
        frame
    }

    /// Decode a single message from a slice starting at `msg_type`.
    pub fn decode_datagram(mut buf: &[u8]) -> Result<Self> {
        if buf.is_empty() {
            bail!("Empty packet");
        }
        let msg_type = buf.get_u8();
        match msg_type {
            MSG_HELLO => {
                ensure_len(buf, 6)?;
                let proto_version = buf.get_u8();
                let pin = buf.get_u32_le();
                let name_len = buf.get_u8() as usize;
                ensure_len(buf, name_len)?;
                let device_name = String::from_utf8_lossy(&buf[..name_len]).into_owned();
                Ok(Message::Hello {
                    proto_version,
                    pin,
                    device_name,
                })
            }
            MSG_HELLO_ACK => {
                ensure_len(buf, 4)?;
                let status = buf.get_u8();
                let udp_port = buf.get_u16_le();
                let capabilities = buf.get_u8();
                Ok(Message::HelloAck {
                    status,
                    udp_port,
                    capabilities,
                })
            }
            MSG_PING => {
                ensure_len(buf, 8)?;
                Ok(Message::Ping(buf.get_u64_le()))
            }
            MSG_PONG => {
                ensure_len(buf, 8)?;
                Ok(Message::Pong(buf.get_u64_le()))
            }
            MSG_MOUSE_MOVE => {
                ensure_len(buf, 4)?;
                Ok(Message::MouseMove {
                    dx: buf.get_i16_le(),
                    dy: buf.get_i16_le(),
                })
            }
            MSG_MOUSE_BUTTON => {
                ensure_len(buf, 2)?;
                let button = MouseButton::try_from(buf.get_u8())?;
                let pressed = buf.get_u8() != 0;
                Ok(Message::MouseButton { button, pressed })
            }
            MSG_MOUSE_SCROLL => {
                ensure_len(buf, 4)?;
                Ok(Message::MouseScroll {
                    dx: buf.get_i16_le(),
                    dy: buf.get_i16_le(),
                })
            }
            MSG_KEY_EVENT => {
                ensure_len(buf, 3)?;
                let key_code = buf.get_u16_le();
                let pressed = buf.get_u8() != 0;
                Ok(Message::KeyEvent { key_code, pressed })
            }
            MSG_TEXT_INPUT => {
                ensure_len(buf, 2)?;
                let len = buf.get_u16_le() as usize;
                ensure_len(buf, len)?;
                let text = String::from_utf8_lossy(&buf[..len]).into_owned();
                Ok(Message::TextInput(text))
            }
            MSG_GAMEPAD_STATE => {
                ensure_len(buf, 12)?;
                Ok(Message::GamepadState(GamepadState {
                    buttons: buf.get_u16_le(),
                    lt: buf.get_u8(),
                    rt: buf.get_u8(),
                    lx: buf.get_i16_le(),
                    ly: buf.get_i16_le(),
                    rx: buf.get_i16_le(),
                    ry: buf.get_i16_le(),
                }))
            }
            MSG_GYRO_DELTA => {
                ensure_len(buf, 7)?;
                let gx = buf.get_i16_le();
                let gy = buf.get_i16_le();
                let gz = buf.get_i16_le();
                let mode = GyroMode::try_from(buf.get_u8())?;
                Ok(Message::GyroDelta { gx, gy, gz, mode })
            }
            MSG_RUMBLE => {
                ensure_len(buf, 4)?;
                Ok(Message::Rumble(RumbleEvent {
                    large_motor: buf.get_u8(),
                    small_motor: buf.get_u8(),
                    duration_ms: buf.get_u16_le(),
                }))
            }
            MSG_RPC_REQ => {
                ensure_len(buf, 8)?;
                let req_id = buf.get_u32_le();
                let len = buf.get_u32_le() as usize;
                ensure_len(buf, len)?;
                let json = String::from_utf8_lossy(&buf[..len]).into_owned();
                Ok(Message::RpcReq { req_id, json })
            }
            MSG_RPC_RES => {
                ensure_len(buf, 8)?;
                let req_id = buf.get_u32_le();
                let len = buf.get_u32_le() as usize;
                ensure_len(buf, len)?;
                let json = String::from_utf8_lossy(&buf[..len]).into_owned();
                Ok(Message::RpcRes { req_id, json })
            }
            other => Err(anyhow!("Unknown message type: 0x{other:02X}")),
        }
    }
}

fn ensure_len(buf: &[u8], needed: usize) -> Result<()> {
    if buf.len() < needed {
        bail!("Truncated packet: need {needed} bytes, got {}", buf.len());
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn roundtrip_all_messages() {
        let samples = vec![
            Message::Hello {
                proto_version: PROTOCOL_VERSION,
                pin: 482910,
                device_name: "Pixel 8 Pro".into(),
            },
            Message::HelloAck {
                status: 0,
                udp_port: 9877,
                capabilities: CAP_MOUSE_KB | CAP_GAMEPAD | CAP_RUMBLE,
            },
            Message::Ping(1234567890),
            Message::Pong(1234567890),
            Message::MouseMove { dx: -15, dy: 42 },
            Message::MouseButton {
                button: MouseButton::Right,
                pressed: true,
            },
            Message::MouseScroll { dx: 0, dy: -120 },
            Message::KeyEvent {
                key_code: 0x0D,
                pressed: true,
            },
            Message::TextInput("Bonjour café 🚀".into()),
            Message::GamepadState(GamepadState {
                buttons: gamepad_btn::A | gamepad_btn::RB | gamepad_btn::DPAD_UP,
                lt: 200,
                rt: 255,
                lx: -32768,
                ly: 32767,
                rx: 1200,
                ry: -4500,
            }),
            Message::GyroDelta {
                gx: 12,
                gy: -34,
                gz: 5,
                mode: GyroMode::Mouse,
            },
            Message::Rumble(RumbleEvent {
                large_motor: 255,
                small_motor: 128,
                duration_ms: 250,
            }),
        ];

        for msg in samples {
            let mut buf = BytesMut::new();
            msg.encode_datagram(&mut buf);
            let decoded = Message::decode_datagram(&buf).expect("decode failed");
            assert_eq!(msg, decoded);
        }
    }
}
