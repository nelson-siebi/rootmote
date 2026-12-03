use crate::protocol::MouseButton;

#[cfg(target_os = "windows")]
mod platform {
    use super::MouseButton;
    use std::mem::size_of;
    use windows_sys::Win32::UI::Input::KeyboardAndMouse::{
        SendInput, INPUT, INPUT_0, INPUT_KEYBOARD, INPUT_MOUSE, KEYBDINPUT, KEYEVENTF_KEYUP,
        KEYEVENTF_UNICODE, MOUSEEVENTF_ABSOLUTE, MOUSEEVENTF_HWHEEL, MOUSEEVENTF_LEFTDOWN,
        MOUSEEVENTF_LEFTUP, MOUSEEVENTF_MIDDLEDOWN, MOUSEEVENTF_MIDDLEUP, MOUSEEVENTF_MOVE,
        MOUSEEVENTF_RIGHTDOWN, MOUSEEVENTF_RIGHTUP, MOUSEEVENTF_VIRTUALDESK, MOUSEEVENTF_WHEEL,
        MOUSEINPUT,
    };

    pub struct OsMouseKb;

    impl OsMouseKb {
        pub fn new() -> anyhow::Result<Self> {
            Ok(Self)
        }

        pub fn mouse_move_abs(&mut self, norm_x: f64, norm_y: f64) {
            let dx = (norm_x.clamp(0.0, 1.0) * 65535.0).round() as i32;
            let dy = (norm_y.clamp(0.0, 1.0) * 65535.0).round() as i32;
            let input = INPUT {
                r#type: INPUT_MOUSE,
                Anonymous: INPUT_0 {
                    mi: MOUSEINPUT {
                        dx,
                        dy,
                        mouseData: 0,
                        dwFlags: MOUSEEVENTF_MOVE | MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_VIRTUALDESK,
                        time: 0,
                        dwExtraInfo: 0,
                    },
                },
            };
            unsafe {
                SendInput(1, &input, size_of::<INPUT>() as i32);
            }
        }

        pub fn mouse_move(&mut self, dx: i32, dy: i32) {
            let input = INPUT {
                r#type: INPUT_MOUSE,
                Anonymous: INPUT_0 {
                    mi: MOUSEINPUT {
                        dx,
                        dy,
                        mouseData: 0,
                        dwFlags: MOUSEEVENTF_MOVE,
                        time: 0,
                        dwExtraInfo: 0,
                    },
                },
            };
            unsafe {
                SendInput(1, &input, size_of::<INPUT>() as i32);
            }
        }

        pub fn mouse_button(&mut self, button: MouseButton, pressed: bool) {
            let flag = match (button, pressed) {
                (MouseButton::Left, true) => MOUSEEVENTF_LEFTDOWN,
                (MouseButton::Left, false) => MOUSEEVENTF_LEFTUP,
                (MouseButton::Right, true) => MOUSEEVENTF_RIGHTDOWN,
                (MouseButton::Right, false) => MOUSEEVENTF_RIGHTUP,
                (MouseButton::Middle, true) => MOUSEEVENTF_MIDDLEDOWN,
                (MouseButton::Middle, false) => MOUSEEVENTF_MIDDLEUP,
            };
            let input = INPUT {
                r#type: INPUT_MOUSE,
                Anonymous: INPUT_0 {
                    mi: MOUSEINPUT {
                        dx: 0,
                        dy: 0,
                        mouseData: 0,
                        dwFlags: flag,
                        time: 0,
                        dwExtraInfo: 0,
                    },
                },
            };
            unsafe {
                SendInput(1, &input, size_of::<INPUT>() as i32);
            }
        }

        pub fn mouse_scroll(&mut self, dx: i32, dy: i32) {
            if dy != 0 {
                let input = INPUT {
                    r#type: INPUT_MOUSE,
                    Anonymous: INPUT_0 {
                        mi: MOUSEINPUT {
                            dx: 0,
                            dy: 0,
                            mouseData: dy as u32,
                            dwFlags: MOUSEEVENTF_WHEEL,
                            time: 0,
                            dwExtraInfo: 0,
                        },
                    },
                };
                unsafe {
                    SendInput(1, &input, size_of::<INPUT>() as i32);
                }
            }
            if dx != 0 {
                let input = INPUT {
                    r#type: INPUT_MOUSE,
                    Anonymous: INPUT_0 {
                        mi: MOUSEINPUT {
                            dx: 0,
                            dy: 0,
                            mouseData: dx as u32,
                            dwFlags: MOUSEEVENTF_HWHEEL,
                            time: 0,
                            dwExtraInfo: 0,
                        },
                    },
                };
                unsafe {
                    SendInput(1, &input, size_of::<INPUT>() as i32);
                }
            }
        }

        pub fn key_event(&mut self, key_code: u16, pressed: bool) {
            let flags = if pressed { 0 } else { KEYEVENTF_KEYUP };
            let input = INPUT {
                r#type: INPUT_KEYBOARD,
                Anonymous: INPUT_0 {
                    ki: KEYBDINPUT {
                        wVk: key_code,
                        wScan: 0,
                        dwFlags: flags,
                        time: 0,
                        dwExtraInfo: 0,
                    },
                },
            };
            unsafe {
                SendInput(1, &input, size_of::<INPUT>() as i32);
            }
        }

        pub fn text_input(&mut self, text: &str) {
            let mut inputs = Vec::with_capacity(text.len() * 2);
            for utf16 in text.encode_utf16() {
                inputs.push(INPUT {
                    r#type: INPUT_KEYBOARD,
                    Anonymous: INPUT_0 {
                        ki: KEYBDINPUT {
                            wVk: 0,
                            wScan: utf16,
                            dwFlags: KEYEVENTF_UNICODE,
                            time: 0,
                            dwExtraInfo: 0,
                        },
                    },
                });
                inputs.push(INPUT {
                    r#type: INPUT_KEYBOARD,
                    Anonymous: INPUT_0 {
                        ki: KEYBDINPUT {
                            wVk: 0,
                            wScan: utf16,
                            dwFlags: KEYEVENTF_UNICODE | KEYEVENTF_KEYUP,
                            time: 0,
                            dwExtraInfo: 0,
                        },
                    },
                });
            }
            if !inputs.is_empty() {
                unsafe {
                    SendInput(
                        inputs.len() as u32,
                        inputs.as_ptr(),
                        size_of::<INPUT>() as i32,
                    );
                }
            }
        }
    }
}

#[cfg(target_os = "linux")]
mod platform {
    use super::MouseButton;
    use anyhow::Context;
    use evdev::{
        uinput::{VirtualDevice, VirtualDeviceBuilder},
        AttributeSet, EventType, InputEvent, Key, RelativeAxisType,
    };

    pub struct OsMouseKb {
        device: VirtualDevice,
    }

    impl OsMouseKb {
        pub fn new() -> anyhow::Result<Self> {
            let mut keys = AttributeSet::<Key>::new();
            keys.insert(Key::BTN_LEFT);
            keys.insert(Key::BTN_RIGHT);
            keys.insert(Key::BTN_MIDDLE);
            // Insert standard keyboard keys (ESC through F12 + arrows + modifiers + media)
            for code in 1..=127u16 {
                keys.insert(Key::new(code));
            }
            keys.insert(Key::KEY_LEFTMETA);
            keys.insert(Key::KEY_VOLUMEUP);
            keys.insert(Key::KEY_VOLUMEDOWN);
            keys.insert(Key::KEY_MUTE);
            keys.insert(Key::KEY_PLAYPAUSE);
            keys.insert(Key::KEY_NEXTSONG);
            keys.insert(Key::KEY_PREVIOUSSONG);

            let mut rel_axes = AttributeSet::<RelativeAxisType>::new();
            rel_axes.insert(RelativeAxisType::REL_X);
            rel_axes.insert(RelativeAxisType::REL_Y);
            rel_axes.insert(RelativeAxisType::REL_WHEEL);
            rel_axes.insert(RelativeAxisType::REL_HWHEEL);

            let device = VirtualDeviceBuilder::new()
                .context("Failed to open /dev/uinput (run scripts/install-linux.sh)")?
                .name("RootMote Virtual Mouse & Keyboard")
                .with_keys(&keys)?
                .with_relative_axes(&rel_axes)?
                .build()?;

            Ok(Self { device })
        }

        pub fn mouse_move(&mut self, dx: i32, dy: i32) {
            let events = [
                InputEvent::new(EventType::RELATIVE, RelativeAxisType::REL_X.0, dx),
                InputEvent::new(EventType::RELATIVE, RelativeAxisType::REL_Y.0, dy),
            ];
            let _ = self.device.emit(&events);
        }

        pub fn mouse_move_abs(&mut self, _norm_x: f64, _norm_y: f64) {
            // On Linux Wayland/X11, relative motion is handled by the mobile trackpad delta.
        }

        pub fn mouse_button(&mut self, button: MouseButton, pressed: bool) {
            let key = match button {
                MouseButton::Left => Key::BTN_LEFT,
                MouseButton::Right => Key::BTN_RIGHT,
                MouseButton::Middle => Key::BTN_MIDDLE,
            };
            let ev = [InputEvent::new(
                EventType::KEY,
                key.code(),
                if pressed { 1 } else { 0 },
            )];
            let _ = self.device.emit(&ev);
        }

        pub fn mouse_scroll(&mut self, dx: i32, dy: i32) {
            let mut events = Vec::with_capacity(2);
            if dy != 0 {
                let steps = (dy / 120).clamp(-10, 10);
                let val = if steps == 0 { dy.signum() } else { steps };
                events.push(InputEvent::new(
                    EventType::RELATIVE,
                    RelativeAxisType::REL_WHEEL.0,
                    val,
                ));
            }
            if dx != 0 {
                let steps = (dx / 120).clamp(-10, 10);
                let val = if steps == 0 { dx.signum() } else { steps };
                events.push(InputEvent::new(
                    EventType::RELATIVE,
                    RelativeAxisType::REL_HWHEEL.0,
                    val,
                ));
            }
            if !events.is_empty() {
                let _ = self.device.emit(&events);
            }
        }

        pub fn key_event(&mut self, key_code: u16, pressed: bool) {
            if let Some(key) = vk_to_linux_key(key_code) {
                let ev = [InputEvent::new(
                    EventType::KEY,
                    key.code(),
                    if pressed { 1 } else { 0 },
                )];
                let _ = self.device.emit(&ev);
            }
        }

        pub fn text_input(&mut self, text: &str) {
            for ch in text.chars() {
                if let Some((key, shift)) = char_to_linux_key(ch) {
                    if shift {
                        let _ = self.device.emit(&[InputEvent::new(
                            EventType::KEY,
                            Key::KEY_LEFTSHIFT.code(),
                            1,
                        )]);
                    }
                    let _ = self.device.emit(&[
                        InputEvent::new(EventType::KEY, key.code(), 1),
                        InputEvent::new(EventType::KEY, key.code(), 0),
                    ]);
                    if shift {
                        let _ = self.device.emit(&[InputEvent::new(
                            EventType::KEY,
                            Key::KEY_LEFTSHIFT.code(),
                            0,
                        )]);
                    }
                }
            }
        }
    }

    fn vk_to_linux_key(vk: u16) -> Option<Key> {
        match vk {
            0x08 => Some(Key::KEY_BACKSPACE),
            0x09 => Some(Key::KEY_TAB),
            0x0D => Some(Key::KEY_ENTER),
            0x10 => Some(Key::KEY_LEFTSHIFT),
            0x11 => Some(Key::KEY_LEFTCTRL),
            0x12 => Some(Key::KEY_LEFTALT),
            0x1B => Some(Key::KEY_ESC),
            0x20 => Some(Key::KEY_SPACE),
            0x25 => Some(Key::KEY_LEFT),
            0x26 => Some(Key::KEY_UP),
            0x27 => Some(Key::KEY_RIGHT),
            0x28 => Some(Key::KEY_DOWN),
            0x2C => Some(Key::KEY_SYSRQ),
            0x2E => Some(Key::KEY_DELETE),
            0x5B => Some(Key::KEY_LEFTMETA),
            0x70 => Some(Key::KEY_F1),
            0x71 => Some(Key::KEY_F2),
            0x72 => Some(Key::KEY_F3),
            0x73 => Some(Key::KEY_F4),
            0x74 => Some(Key::KEY_F5),
            0x75 => Some(Key::KEY_F6),
            0x76 => Some(Key::KEY_F7),
            0x77 => Some(Key::KEY_F8),
            0x78 => Some(Key::KEY_F9),
            0x79 => Some(Key::KEY_F10),
            0x7A => Some(Key::KEY_F11),
            0x7B => Some(Key::KEY_F12),
            0xAD => Some(Key::KEY_MUTE),
            0xAE => Some(Key::KEY_VOLUMEDOWN),
            0xAF => Some(Key::KEY_VOLUMEUP),
            0xB0 => Some(Key::KEY_NEXTSONG),
            0xB1 => Some(Key::KEY_PREVIOUSSONG),
            0xB3 => Some(Key::KEY_PLAYPAUSE),
            0x30 => Some(Key::KEY_0),
            0x31 => Some(Key::KEY_1),
            0x32 => Some(Key::KEY_2),
            0x33 => Some(Key::KEY_3),
            0x34 => Some(Key::KEY_4),
            0x35 => Some(Key::KEY_5),
            0x36 => Some(Key::KEY_6),
            0x37 => Some(Key::KEY_7),
            0x38 => Some(Key::KEY_8),
            0x39 => Some(Key::KEY_9),
            0x41 => Some(Key::KEY_A),
            0x42 => Some(Key::KEY_B),
            0x43 => Some(Key::KEY_C),
            0x44 => Some(Key::KEY_D),
            0x45 => Some(Key::KEY_E),
            0x46 => Some(Key::KEY_F),
            0x47 => Some(Key::KEY_G),
            0x48 => Some(Key::KEY_H),
            0x49 => Some(Key::KEY_I),
            0x4A => Some(Key::KEY_J),
            0x4B => Some(Key::KEY_K),
            0x4C => Some(Key::KEY_L),
            0x4D => Some(Key::KEY_M),
            0x4E => Some(Key::KEY_N),
            0x4F => Some(Key::KEY_O),
            0x50 => Some(Key::KEY_P),
            0x51 => Some(Key::KEY_Q),
            0x52 => Some(Key::KEY_R),
            0x53 => Some(Key::KEY_S),
            0x54 => Some(Key::KEY_T),
            0x55 => Some(Key::KEY_U),
            0x56 => Some(Key::KEY_V),
            0x57 => Some(Key::KEY_W),
            0x58 => Some(Key::KEY_X),
            0x59 => Some(Key::KEY_Y),
            0x5A => Some(Key::KEY_Z),
            _ => None,
        }
    }

    fn char_to_linux_key(ch: char) -> Option<(Key, bool)> {
        let upper = ch.is_ascii_uppercase();
        let key = match ch.to_ascii_lowercase() {
            'a' => Key::KEY_A,
            'b' => Key::KEY_B,
            'c' => Key::KEY_C,
            'd' => Key::KEY_D,
            'e' => Key::KEY_E,
            'f' => Key::KEY_F,
            'g' => Key::KEY_G,
            'h' => Key::KEY_H,
            'i' => Key::KEY_I,
            'j' => Key::KEY_J,
            'k' => Key::KEY_K,
            'l' => Key::KEY_L,
            'm' => Key::KEY_M,
            'n' => Key::KEY_N,
            'o' => Key::KEY_O,
            'p' => Key::KEY_P,
            'q' => Key::KEY_Q,
            'r' => Key::KEY_R,
            's' => Key::KEY_S,
            't' => Key::KEY_T,
            'u' => Key::KEY_U,
            'v' => Key::KEY_V,
            'w' => Key::KEY_W,
            'x' => Key::KEY_X,
            'y' => Key::KEY_Y,
            'z' => Key::KEY_Z,
            '0' => Key::KEY_0,
            '1' => Key::KEY_1,
            '2' => Key::KEY_2,
            '3' => Key::KEY_3,
            '4' => Key::KEY_4,
            '5' => Key::KEY_5,
            '6' => Key::KEY_6,
            '7' => Key::KEY_7,
            '8' => Key::KEY_8,
            '9' => Key::KEY_9,
            ' ' => Key::KEY_SPACE,
            '\n' => Key::KEY_ENTER,
            '\t' => Key::KEY_TAB,
            '.' => Key::KEY_DOT,
            ',' => Key::KEY_COMMA,
            '-' => Key::KEY_MINUS,
            '=' => Key::KEY_EQUAL,
            '/' => Key::KEY_SLASH,
            ';' => Key::KEY_SEMICOLON,
            '\'' => Key::KEY_APOSTROPHE,
            _ => return None,
        };
        Some((key, upper))
    }
}

pub use platform::OsMouseKb;
