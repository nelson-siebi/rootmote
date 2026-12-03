pub mod gamepad;
pub mod mouse_kb;

use crate::protocol::{
    GamepadState, GyroMode, Message, RumbleEvent, CAP_GAMEPAD, CAP_MOUSE_KB, CAP_RUMBLE,
};
use tokio::sync::broadcast;
use tracing::{debug, warn};

pub struct InputEngine {
    mouse_kb: mouse_kb::OsMouseKb,
    gamepad: Option<gamepad::OsGamepad>,
    last_gamepad: GamepadState,
    rumble_tx: broadcast::Sender<RumbleEvent>,
}

impl InputEngine {
    pub fn new(rumble_tx: broadcast::Sender<RumbleEvent>) -> anyhow::Result<Self> {
        let mouse_kb = mouse_kb::OsMouseKb::new()?;
        let gamepad = match gamepad::OsGamepad::new(rumble_tx.clone()) {
            Ok(gp) => Some(gp),
            Err(err) => {
                warn!("Virtual gamepad unavailable ({err}). Mouse & keyboard remain fully active.");
                None
            }
        };

        Ok(Self {
            mouse_kb,
            gamepad,
            last_gamepad: GamepadState::default(),
            rumble_tx,
        })
    }

    pub fn capabilities(&self) -> u8 {
        let mut caps = CAP_MOUSE_KB;
        if let Some(ref gp) = self.gamepad {
            caps |= CAP_GAMEPAD;
            if gp.supports_rumble() {
                caps |= CAP_RUMBLE;
            }
        }
        caps
    }

    pub fn trigger_test_rumble(&self, large: u8, small: u8, duration_ms: u16) {
        let _ = self.rumble_tx.send(RumbleEvent {
            large_motor: large,
            small_motor: small,
            duration_ms,
        });
    }

    pub fn handle_message(&mut self, msg: Message) {
        match msg {
            Message::MouseMove { dx, dy } => {
                self.mouse_kb.mouse_move(dx as i32, dy as i32);
            }
            Message::MouseButton { button, pressed } => {
                self.mouse_kb.mouse_button(button, pressed);
            }
            Message::MouseScroll { dx, dy } => {
                self.mouse_kb.mouse_scroll(dx as i32, dy as i32);
            }
            Message::KeyEvent { key_code, pressed } => {
                self.mouse_kb.key_event(key_code, pressed);
            }
            Message::TextInput(text) => {
                self.mouse_kb.text_input(&text);
            }
            Message::GamepadState(state) => {
                self.last_gamepad = state;
                if let Some(ref mut gp) = self.gamepad {
                    gp.update(&state);
                } else {
                    debug!("GamepadState received but virtual gamepad is not active");
                }
            }
            Message::GyroDelta { gx, gy, gz, mode } => match mode {
                GyroMode::Mouse => {
                    // Map yaw (gz) and pitch (gx) to smooth mouse cursor movement
                    let dx = (-gz as i32) / 10;
                    let dy = (-gx as i32) / 10;
                    if dx != 0 || dy != 0 {
                        self.mouse_kb.mouse_move(dx, dy);
                    }
                }
                GyroMode::RightStick => {
                    let _ = gy;
                    let rx = ((-gz as i32) * 16).clamp(i16::MIN as i32, i16::MAX as i32) as i16;
                    let ry = ((gx as i32) * 16).clamp(i16::MIN as i32, i16::MAX as i32) as i16;
                    let mut st = self.last_gamepad;
                    st.rx = st.rx.saturating_add(rx);
                    st.ry = st.ry.saturating_add(ry);
                    if let Some(ref mut gp) = self.gamepad {
                        gp.update(&st);
                    }
                }
            },
            _ => {}
        }
    }
}
