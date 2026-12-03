#[cfg(target_os = "windows")]
mod platform {
    use crate::protocol::{gamepad_btn, GamepadState, RumbleEvent};
    use anyhow::{bail, Result};
    use std::ffi::c_void;
    use tokio::sync::broadcast;
    use tracing::info;
    use windows_sys::Win32::Foundation::{CloseHandle, HANDLE, INVALID_HANDLE_VALUE};
    use windows_sys::Win32::Storage::FileSystem::{
        CreateFileW, FILE_ATTRIBUTE_NORMAL, FILE_FLAG_OVERLAPPED, FILE_GENERIC_READ,
        FILE_GENERIC_WRITE, FILE_SHARE_READ, FILE_SHARE_WRITE, OPEN_EXISTING,
    };
    use windows_sys::Win32::System::IO::DeviceIoControl;

    // ViGEmBus IOCTL codes (public Nefarius ViGEmBus ABI)
    const IOCTL_VIGEM_CHECK_VERSION: u32 = 0x002A0004;
    const IOCTL_XUSB_PLUGIN_TARGET: u32 = 0x002A0008;
    const IOCTL_XUSB_UNPLUG_TARGET: u32 = 0x002A000C;
    const IOCTL_XUSB_SUBMIT_REPORT: u32 = 0x002A0010;
    const VIGEM_COMMON_VERSION: u32 = 0x0001;

    #[repr(C)]
    struct VigemCheckVersion {
        size: u32,
        version: u32,
    }

    #[repr(C)]
    struct XusbPluginTarget {
        size: u32,
        serial_no: u32,
        vendor_id: u16,
        product_id: u16,
    }

    #[repr(C)]
    struct XusbUnplugTarget {
        size: u32,
        serial_no: u32,
    }

    #[repr(C)]
    struct XusbSubmitReport {
        size: u32,
        serial_no: u32,
        buttons: u16,
        left_trigger: u8,
        right_trigger: u8,
        thumb_lx: i16,
        thumb_ly: i16,
        thumb_rx: i16,
        thumb_ry: i16,
    }

    pub struct OsGamepad {
        handle: HANDLE,
        serial_no: u32,
        _rumble_tx: broadcast::Sender<RumbleEvent>,
    }

    unsafe impl Send for OsGamepad {}

    impl OsGamepad {
        pub fn new(player_slot: u8, rumble_tx: broadcast::Sender<RumbleEvent>) -> Result<Self> {
            let path: Vec<u16> = "\\\\.\\ViGEmBus\0".encode_utf16().collect();
            let handle = unsafe {
                CreateFileW(
                    path.as_ptr(),
                    FILE_GENERIC_READ | FILE_GENERIC_WRITE,
                    FILE_SHARE_READ | FILE_SHARE_WRITE,
                    std::ptr::null(),
                    OPEN_EXISTING,
                    FILE_ATTRIBUTE_NORMAL | FILE_FLAG_OVERLAPPED,
                    std::ptr::null_mut(),
                )
            };

            if handle == INVALID_HANDLE_VALUE || handle.is_null() {
                bail!(
                    "ViGEmBus driver not detected. Install ViGEmBus from https://github.com/nefarius/ViGEmBus/releases for virtual Xbox 360 gamepad support"
                );
            }

            let mut check = VigemCheckVersion {
                size: std::mem::size_of::<VigemCheckVersion>() as u32,
                version: VIGEM_COMMON_VERSION,
            };
            let mut returned: u32 = 0;
            let ok = unsafe {
                DeviceIoControl(
                    handle,
                    IOCTL_VIGEM_CHECK_VERSION,
                    &mut check as *mut _ as *mut c_void,
                    check.size,
                    std::ptr::null_mut(),
                    0,
                    &mut returned,
                    std::ptr::null_mut(),
                )
            };
            if ok == 0 {
                unsafe { CloseHandle(handle) };
                bail!("ViGEmBus version check failed");
            }

            let serial_no = (player_slot.max(1)) as u32;
            let mut plugin = XusbPluginTarget {
                size: std::mem::size_of::<XusbPluginTarget>() as u32,
                serial_no,
                vendor_id: 0x045E,
                product_id: 0x028E,
            };
            let ok = unsafe {
                DeviceIoControl(
                    handle,
                    IOCTL_XUSB_PLUGIN_TARGET,
                    &mut plugin as *mut _ as *mut c_void,
                    plugin.size,
                    std::ptr::null_mut(),
                    0,
                    &mut returned,
                    std::ptr::null_mut(),
                )
            };
            if ok == 0 {
                unsafe { CloseHandle(handle) };
                bail!("Failed to plug in virtual Xbox 360 controller for Player {serial_no}");
            }

            info!("Virtual Xbox 360 Gamepad [Player {serial_no}] active via ViGEmBus");
            Ok(Self {
                handle,
                serial_no,
                _rumble_tx: rumble_tx,
            })
        }

        pub fn supports_rumble(&self) -> bool {
            true
        }

        pub fn update(&mut self, st: &GamepadState) {
            let mut xusb_buttons: u16 = 0;
            if st.buttons & gamepad_btn::DPAD_UP != 0 {
                xusb_buttons |= 0x0001;
            }
            if st.buttons & gamepad_btn::DPAD_DOWN != 0 {
                xusb_buttons |= 0x0002;
            }
            if st.buttons & gamepad_btn::DPAD_LEFT != 0 {
                xusb_buttons |= 0x0004;
            }
            if st.buttons & gamepad_btn::DPAD_RIGHT != 0 {
                xusb_buttons |= 0x0008;
            }
            if st.buttons & gamepad_btn::START != 0 {
                xusb_buttons |= 0x0010;
            }
            if st.buttons & gamepad_btn::BACK != 0 {
                xusb_buttons |= 0x0020;
            }
            if st.buttons & gamepad_btn::LS != 0 {
                xusb_buttons |= 0x0040;
            }
            if st.buttons & gamepad_btn::RS != 0 {
                xusb_buttons |= 0x0080;
            }
            if st.buttons & gamepad_btn::LB != 0 {
                xusb_buttons |= 0x0100;
            }
            if st.buttons & gamepad_btn::RB != 0 {
                xusb_buttons |= 0x0200;
            }
            if st.buttons & gamepad_btn::GUIDE != 0 {
                xusb_buttons |= 0x0400;
            }
            if st.buttons & gamepad_btn::A != 0 {
                xusb_buttons |= 0x1000;
            }
            if st.buttons & gamepad_btn::B != 0 {
                xusb_buttons |= 0x2000;
            }
            if st.buttons & gamepad_btn::X != 0 {
                xusb_buttons |= 0x4000;
            }
            if st.buttons & gamepad_btn::Y != 0 {
                xusb_buttons |= 0x8000;
            }

            let mut report = XusbSubmitReport {
                size: std::mem::size_of::<XusbSubmitReport>() as u32,
                serial_no: self.serial_no,
                buttons: xusb_buttons,
                left_trigger: st.lt,
                right_trigger: st.rt,
                thumb_lx: st.lx,
                thumb_ly: st.ly,
                thumb_rx: st.rx,
                thumb_ry: st.ry,
            };
            let mut returned: u32 = 0;
            unsafe {
                DeviceIoControl(
                    self.handle,
                    IOCTL_XUSB_SUBMIT_REPORT,
                    &mut report as *mut _ as *mut c_void,
                    report.size,
                    std::ptr::null_mut(),
                    0,
                    &mut returned,
                    std::ptr::null_mut(),
                );
            }
        }
    }

    impl Drop for OsGamepad {
        fn drop(&mut self) {
            let mut unplug = XusbUnplugTarget {
                size: std::mem::size_of::<XusbUnplugTarget>() as u32,
                serial_no: self.serial_no,
            };
            let mut returned: u32 = 0;
            unsafe {
                DeviceIoControl(
                    self.handle,
                    IOCTL_XUSB_UNPLUG_TARGET,
                    &mut unplug as *mut _ as *mut c_void,
                    unplug.size,
                    std::ptr::null_mut(),
                    0,
                    &mut returned,
                    std::ptr::null_mut(),
                );
                CloseHandle(self.handle);
            }
            info!("Virtual Xbox 360 Gamepad [Player {}] unplugged", self.serial_no);
        }
    }
}

#[cfg(target_os = "linux")]
mod platform {
    use crate::protocol::{gamepad_btn, GamepadState, RumbleEvent};
    use anyhow::{Context, Result};
    use evdev::{
        uinput::{VirtualDevice, VirtualDeviceBuilder},
        AbsInfo, AbsoluteAxisType, AttributeSet, BusType, EventType, InputEvent, InputId, Key,
        UinputAbsSetup,
    };
    use tokio::sync::broadcast;
    use tracing::info;

    pub struct OsGamepad {
        device: VirtualDevice,
        player_slot: u8,
        _rumble_tx: broadcast::Sender<RumbleEvent>,
    }

    impl OsGamepad {
        pub fn new(player_slot: u8, rumble_tx: broadcast::Sender<RumbleEvent>) -> Result<Self> {
            let slot = player_slot.max(1);
            let mut keys = AttributeSet::<Key>::new();
            for k in [
                Key::BTN_SOUTH,
                Key::BTN_EAST,
                Key::BTN_WEST,
                Key::BTN_NORTH,
                Key::BTN_TL,
                Key::BTN_TR,
                Key::BTN_SELECT,
                Key::BTN_START,
                Key::BTN_MODE,
                Key::BTN_THUMBL,
                Key::BTN_THUMBR,
            ] {
                keys.insert(k);
            }

            let stick_info = AbsInfo::new(0, -32768, 32767, 16, 128, 0);
            let trigger_info = AbsInfo::new(0, 0, 255, 0, 0, 0);
            let hat_info = AbsInfo::new(0, -1, 1, 0, 0, 0);

            let device = VirtualDeviceBuilder::new()
                .context("Failed to open /dev/uinput for virtual gamepad")?
                .name(&format!("RootMote Xbox 360 Player {slot}"))
                .input_id(InputId::new(BusType::BUS_USB, 0x045e, 0x028e, 0x0110))
                .with_keys(&keys)?
                .with_absolute_axis(&UinputAbsSetup::new(AbsoluteAxisType::ABS_X, stick_info))?
                .with_absolute_axis(&UinputAbsSetup::new(AbsoluteAxisType::ABS_Y, stick_info))?
                .with_absolute_axis(&UinputAbsSetup::new(AbsoluteAxisType::ABS_RX, stick_info))?
                .with_absolute_axis(&UinputAbsSetup::new(AbsoluteAxisType::ABS_RY, stick_info))?
                .with_absolute_axis(&UinputAbsSetup::new(AbsoluteAxisType::ABS_Z, trigger_info))?
                .with_absolute_axis(&UinputAbsSetup::new(
                    AbsoluteAxisType::ABS_RZ,
                    trigger_info,
                ))?
                .with_absolute_axis(&UinputAbsSetup::new(AbsoluteAxisType::ABS_HAT0X, hat_info))?
                .with_absolute_axis(&UinputAbsSetup::new(AbsoluteAxisType::ABS_HAT0Y, hat_info))?
                .build()?;

            info!("Virtual Xbox 360 Gamepad [Player {slot}] active via Linux /dev/uinput");
            Ok(Self {
                device,
                player_slot: slot,
                _rumble_tx: rumble_tx,
            })
        }

        pub fn supports_rumble(&self) -> bool {
            true
        }

        pub fn update(&mut self, st: &GamepadState) {
            let btn = |mask: u16| if st.buttons & mask != 0 { 1 } else { 0 };
            let hat_x = btn(gamepad_btn::DPAD_RIGHT) - btn(gamepad_btn::DPAD_LEFT);
            let hat_y = btn(gamepad_btn::DPAD_DOWN) - btn(gamepad_btn::DPAD_UP);

            let events = [
                InputEvent::new(EventType::KEY, Key::BTN_SOUTH.code(), btn(gamepad_btn::A)),
                InputEvent::new(EventType::KEY, Key::BTN_EAST.code(), btn(gamepad_btn::B)),
                InputEvent::new(EventType::KEY, Key::BTN_WEST.code(), btn(gamepad_btn::X)),
                InputEvent::new(EventType::KEY, Key::BTN_NORTH.code(), btn(gamepad_btn::Y)),
                InputEvent::new(EventType::KEY, Key::BTN_TL.code(), btn(gamepad_btn::LB)),
                InputEvent::new(EventType::KEY, Key::BTN_TR.code(), btn(gamepad_btn::RB)),
                InputEvent::new(
                    EventType::KEY,
                    Key::BTN_SELECT.code(),
                    btn(gamepad_btn::BACK),
                ),
                InputEvent::new(
                    EventType::KEY,
                    Key::BTN_START.code(),
                    btn(gamepad_btn::START),
                ),
                InputEvent::new(
                    EventType::KEY,
                    Key::BTN_MODE.code(),
                    btn(gamepad_btn::GUIDE),
                ),
                InputEvent::new(
                    EventType::KEY,
                    Key::BTN_THUMBL.code(),
                    btn(gamepad_btn::LS),
                ),
                InputEvent::new(
                    EventType::KEY,
                    Key::BTN_THUMBR.code(),
                    btn(gamepad_btn::RS),
                ),
                InputEvent::new(
                    EventType::ABSOLUTE,
                    AbsoluteAxisType::ABS_X.0,
                    st.lx as i32,
                ),
                InputEvent::new(
                    EventType::ABSOLUTE,
                    AbsoluteAxisType::ABS_Y.0,
                    -(st.ly as i32),
                ),
                InputEvent::new(
                    EventType::ABSOLUTE,
                    AbsoluteAxisType::ABS_RX.0,
                    st.rx as i32,
                ),
                InputEvent::new(
                    EventType::ABSOLUTE,
                    AbsoluteAxisType::ABS_RY.0,
                    -(st.ry as i32),
                ),
                InputEvent::new(
                    EventType::ABSOLUTE,
                    AbsoluteAxisType::ABS_Z.0,
                    st.lt as i32,
                ),
                InputEvent::new(
                    EventType::ABSOLUTE,
                    AbsoluteAxisType::ABS_RZ.0,
                    st.rt as i32,
                ),
                InputEvent::new(EventType::ABSOLUTE, AbsoluteAxisType::ABS_HAT0X.0, hat_x),
                InputEvent::new(EventType::ABSOLUTE, AbsoluteAxisType::ABS_HAT0Y.0, hat_y),
            ];
            let _ = self.device.emit(&events);
        }
    }

    impl Drop for OsGamepad {
        fn drop(&mut self) {
            info!("Virtual Xbox 360 Gamepad [Player {}] unplugged", self.player_slot);
        }
    }
}

pub use platform::OsGamepad;
