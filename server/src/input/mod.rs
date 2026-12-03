pub mod gamepad;
pub mod mouse_kb;

use crate::protocol::{
    GamepadState, GyroMode, Message, RumbleEvent, CAP_GAMEPAD, CAP_MOUSE_KB, CAP_RUMBLE,
};
use std::collections::HashMap;
use tokio::sync::broadcast;
use tracing::{debug, info, warn};

pub const MAX_PLAYERS: u8 = 4;

struct PlayerController {
    gamepad: Option<gamepad::OsGamepad>,
    last_state: GamepadState,
}

pub struct InputEngine {
    mouse_kb: mouse_kb::OsMouseKb,
    players: HashMap<u8, PlayerController>,
    gamepad_driver_ok: bool,
    rumble_tx: broadcast::Sender<RumbleEvent>,
}

impl InputEngine {
    pub fn new(rumble_tx: broadcast::Sender<RumbleEvent>) -> anyhow::Result<Self> {
        let mouse_kb = mouse_kb::OsMouseKb::new()?;
        // Probe virtual gamepad driver availability once at startup (Player 1 probe)
        let gamepad_driver_ok = match gamepad::OsGamepad::new(1, rumble_tx.clone()) {
            Ok(_probe) => true,
            Err(err) => {
                warn!("Virtual gamepad unavailable ({err}). Mouse & keyboard remain fully active.");
                false
            }
        };

        Ok(Self {
            mouse_kb,
            players: HashMap::new(),
            gamepad_driver_ok,
            rumble_tx,
        })
    }

    /// Allocates the lowest available player slot (1..=4) and plugs in a distinct virtual controller.
    pub fn allocate_player(&mut self) -> u8 {
        let slot = (1..=MAX_PLAYERS)
            .find(|s| !self.players.contains_key(s))
            .unwrap_or(1);

        let gp = if self.gamepad_driver_ok {
            match gamepad::OsGamepad::new(slot, self.rumble_tx.clone()) {
                Ok(g) => Some(g),
                Err(e) => {
                    warn!("Could not attach virtual gamepad for Player {slot}: {e}");
                    None
                }
            }
        } else {
            None
        };

        self.players.insert(
            slot,
            PlayerController {
                gamepad: gp,
                last_state: GamepadState::default(),
            },
        );
        info!("Assigned Player slot J{slot} (active players: {})", self.players.len());
        slot
    }

    /// Releases a player slot and cleanly unplugs their virtual controller.
    pub fn release_player(&mut self, slot: u8) {
        if self.players.remove(&slot).is_some() {
            info!("Released Player slot J{slot} (active players: {})", self.players.len());
        }
    }

    /// Returns capabilities bitmask; upper 4 bits encode assigned player slot (1..=4).
    pub fn capabilities_for(&self, slot: u8) -> u8 {
        let mut caps = CAP_MOUSE_KB;
        if let Some(p) = self.players.get(&slot) {
            if let Some(ref gp) = p.gamepad {
                caps |= CAP_GAMEPAD;
                if gp.supports_rumble() {
                    caps |= CAP_RUMBLE;
                }
            }
        }
        caps | ((slot & 0x0F) << 4)
    }

    pub fn capabilities(&self) -> u8 {
        let mut caps = CAP_MOUSE_KB;
        if self.gamepad_driver_ok {
            caps |= CAP_GAMEPAD | CAP_RUMBLE;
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

    pub fn handle_message(&mut self, player_slot: u8, msg: Message) {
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
                if let Some(player) = self.players.get_mut(&player_slot) {
                    player.last_state = state;
                    if let Some(ref mut gp) = player.gamepad {
                        gp.update(&state);
                    } else {
                        debug!("GamepadState [J{player_slot}] received (driver inactive)");
                    }
                }
            }
            Message::GyroDelta { gx, gy, gz, mode } => match mode {
                GyroMode::Mouse => {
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
                    if let Some(player) = self.players.get_mut(&player_slot) {
                        let mut st = player.last_state;
                        st.rx = st.rx.saturating_add(rx);
                        st.ry = st.ry.saturating_add(ry);
                        if let Some(ref mut gp) = player.gamepad {
                            gp.update(&st);
                        }
                    }
                }
            },
            _ => {}
        }
    }
}
