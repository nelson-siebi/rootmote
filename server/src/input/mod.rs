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

    pub fn mouse_move_abs(&mut self, norm_x: f64, norm_y: f64) {
        self.mouse_kb.mouse_move_abs(norm_x, norm_y);
    }

    pub fn mouse_click_at(&mut self, norm_x: f64, norm_y: f64, right: bool) {
        use crate::protocol::MouseButton;
        self.mouse_kb.mouse_move_abs(norm_x, norm_y);
        let btn = if right {
            MouseButton::Right
        } else {
            MouseButton::Left
        };
        self.mouse_kb.mouse_button(btn.clone(), true);
        self.mouse_kb.mouse_button(btn, false);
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
                    let prev = player.last_state;
                    player.last_state = state;
                    if let Some(ref mut gp) = player.gamepad {
                        gp.update(&state);
                    } else {
                        // Driverless Universal Fallback: distinct keymaps per player slot (1..=4)
                        apply_gamepad_kb_mouse_fallback(&mut self.mouse_kb, player_slot, &prev, &state);
                        debug!("GamepadState [slot {player_slot}] mapped via universal KB/Mouse mode");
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
                        } else {
                            let dx = (-gz as i32) / 10;
                            let dy = (-gx as i32) / 10;
                            if dx != 0 || dy != 0 {
                                self.mouse_kb.mouse_move(dx, dy);
                            }
                        }
                    }
                }
            },
            _ => {}
        }
    }
}

/// Maps virtual gamepad inputs to distinct PC Keyboard & Mouse controls per player slot (1..=4)
/// when no virtual XInput kernel driver (ViGEmBus / uinput) is installed.
fn apply_gamepad_kb_mouse_fallback(
    kb: &mut mouse_kb::OsMouseKb,
    player_slot: u8,
    prev: &GamepadState,
    curr: &GamepadState,
) {
    use crate::protocol::{gamepad_btn, MouseButton};

    const THRESH: i16 = 10_000;

    match player_slot {
        // Player 1: WASD + Mouse camera + Left/Right Click + Space/Ctrl/R/E/Q/F
        1 => {
            sync_key(kb, 0x57, prev.ly > THRESH, curr.ly > THRESH); // W
            sync_key(kb, 0x53, prev.ly < -THRESH, curr.ly < -THRESH); // S
            sync_key(kb, 0x41, prev.lx < -THRESH, curr.lx < -THRESH); // A
            sync_key(kb, 0x44, prev.lx > THRESH, curr.lx > THRESH); // D

            if curr.rx.abs() > 4000 || curr.ry.abs() > 4000 {
                let dx = (curr.rx as i32) / 2200;
                let dy = -(curr.ry as i32) / 2200;
                if dx != 0 || dy != 0 {
                    kb.mouse_move(dx, dy);
                }
            }

            let prev_rt = prev.rt > 100;
            let curr_rt = curr.rt > 100;
            if prev_rt != curr_rt {
                kb.mouse_button(MouseButton::Left, curr_rt);
            }
            let prev_lt = prev.lt > 100;
            let curr_lt = curr.lt > 100;
            if prev_lt != curr_lt {
                kb.mouse_button(MouseButton::Right, curr_lt);
            }

            let mappings: &[(u16, u16)] = &[
                (gamepad_btn::A, 0x20),          // Space
                (gamepad_btn::B, 0x11),          // Ctrl
                (gamepad_btn::X, 0x52),          // R
                (gamepad_btn::Y, 0x45),          // E
                (gamepad_btn::LB, 0x51),         // Q
                (gamepad_btn::RB, 0x46),         // F
                (gamepad_btn::START, 0x1B),      // Esc
                (gamepad_btn::BACK, 0x09),       // Tab
                (gamepad_btn::DPAD_UP, 0x26),    // Up
                (gamepad_btn::DPAD_DOWN, 0x28),  // Down
                (gamepad_btn::DPAD_LEFT, 0x25),  // Left
                (gamepad_btn::DPAD_RIGHT, 0x27), // Right
            ];
            for &(mask, vk) in mappings {
                sync_key(kb, vk, (prev.buttons & mask) != 0, (curr.buttons & mask) != 0);
            }
        }
        // Player 2: Arrow keys + Enter/Shift/Numpad 0..5 (zero conflict with Player 1!)
        2 => {
            sync_key(kb, 0x26, prev.ly > THRESH, curr.ly > THRESH); // Arrow Up
            sync_key(kb, 0x28, prev.ly < -THRESH, curr.ly < -THRESH); // Arrow Down
            sync_key(kb, 0x25, prev.lx < -THRESH, curr.lx < -THRESH); // Arrow Left
            sync_key(kb, 0x27, prev.lx > THRESH, curr.lx > THRESH); // Arrow Right

            sync_key(kb, 0x64, prev.lt > 100, curr.lt > 100); // Numpad 4
            sync_key(kb, 0x65, prev.rt > 100, curr.rt > 100); // Numpad 5

            let mappings: &[(u16, u16)] = &[
                (gamepad_btn::A, 0x0D),     // Enter
                (gamepad_btn::B, 0x10),     // Shift
                (gamepad_btn::X, 0x60),     // Numpad 0
                (gamepad_btn::Y, 0x61),     // Numpad 1
                (gamepad_btn::LB, 0x62),    // Numpad 2
                (gamepad_btn::RB, 0x63),    // Numpad 3
                (gamepad_btn::START, 0x08), // Backspace
            ];
            for &(mask, vk) in mappings {
                sync_key(kb, vk, (prev.buttons & mask) != 0, (curr.buttons & mask) != 0);
            }
        }
        // Player 3: IJKL + U/O/H/Y
        3 => {
            sync_key(kb, 0x49, prev.ly > THRESH, curr.ly > THRESH); // I
            sync_key(kb, 0x4B, prev.ly < -THRESH, curr.ly < -THRESH); // K
            sync_key(kb, 0x4A, prev.lx < -THRESH, curr.lx < -THRESH); // J
            sync_key(kb, 0x4C, prev.lx > THRESH, curr.lx > THRESH); // L
            sync_key(kb, 0x55, (prev.buttons & gamepad_btn::A) != 0, (curr.buttons & gamepad_btn::A) != 0); // U
            sync_key(kb, 0x4F, (prev.buttons & gamepad_btn::B) != 0, (curr.buttons & gamepad_btn::B) != 0); // O
            sync_key(kb, 0x48, (prev.buttons & gamepad_btn::X) != 0, (curr.buttons & gamepad_btn::X) != 0); // H
            sync_key(kb, 0x59, (prev.buttons & gamepad_btn::Y) != 0, (curr.buttons & gamepad_btn::Y) != 0); // Y
        }
        // Player 4: Numpad 8456 + 7/9
        _ => {
            sync_key(kb, 0x68, prev.ly > THRESH, curr.ly > THRESH); // Numpad 8
            sync_key(kb, 0x65, prev.ly < -THRESH, curr.ly < -THRESH); // Numpad 5
            sync_key(kb, 0x64, prev.lx < -THRESH, curr.lx < -THRESH); // Numpad 4
            sync_key(kb, 0x66, prev.lx > THRESH, curr.lx > THRESH); // Numpad 6
            sync_key(kb, 0x67, (prev.buttons & gamepad_btn::A) != 0, (curr.buttons & gamepad_btn::A) != 0); // Numpad 7
            sync_key(kb, 0x69, (prev.buttons & gamepad_btn::B) != 0, (curr.buttons & gamepad_btn::B) != 0); // Numpad 9
        }
    }
}

fn sync_key(kb: &mut mouse_kb::OsMouseKb, vk: u16, was_down: bool, is_down: bool) {
    if was_down != is_down {
        kb.key_event(vk, is_down);
    }
}
