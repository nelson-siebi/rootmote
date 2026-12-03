<p align="center">
  <img src="assets/rootmote_logo.jpg" alt="RootMote Logo" width="140" />
</p>

# RootMote

**RootMote** is an open-source, ultra-low-latency PC remote control & virtual gamepad suite for **Windows**, **Ubuntu / Kali Linux**, and **Android**.

Built with a **Rust** desktop host and a **Flutter** Android client communicating over a compact binary protocol (120–250 Hz), RootMote delivers instant pairing and smooth input across **Wi-Fi**, **USB**, **Bluetooth**, and *(coming in V2)* **Internet P2P**.

---

## Features

- **Instant Multi-Transport Connectivity**
  - **Wi-Fi LAN**: Auto-discovery via mDNS + 1-scan QR Code pairing (TCP control + UDP real-time stream).
  - **USB**: Zero-config `adb reverse` tunnel for sub-millisecond latency without Wi-Fi.
  - **Bluetooth**: RFCOMM SPP connection for cable-free, router-free control.
  - **Internet (V2)**: Modular `Transport` architecture ready for P2P/WebRTC relay.
- **Precision Touchpad & Mouse**: Multi-touch gestures (left/right click, 2-finger scroll, drag & drop), smooth pointer acceleration.
- **Full Keyboard & System Shortcuts**: Text typing, modifier keys (`Ctrl`, `Alt`, `Win/Super`, `Shift`), function keys, and quick shortcuts.
- **Ultra-Fluid Virtual Gamepad**:
  - Multi-touch 120 Hz analog sticks, triggers (`LT`/`RT`), D-Pad, and ABXY buttons.
  - **Gyroscope Aiming**: Map phone gyroscope to right stick or mouse cursor.
  - **Haptic Rumble Feedback**: PC game vibrations (`ForceFeedback` / ViGEm) sent back to the phone in real time.
- **Cross-Platform Host**: Native Win32 + ViGEmBus on Windows, native `/dev/uinput` on Ubuntu & Kali Linux (works on both **X11** and **Wayland**).

---

## Repository Structure

```text
rootmote/
├── docs/protocol.md          # Binary protocol specification (v1)
├── server/                   # Rust PC Server (Windows, Ubuntu, Kali)
├── mobile/                   # Flutter Android Client
├── scripts/                  # Setup helpers for Windows & Ubuntu/Kali
└── .github/workflows/        # Automated CI builds (Windows, Linux, Android APK)
```

---

## Quick Start

### 1. Desktop Server (Windows / Ubuntu / Kali)

```bash
cd server
cargo run --release
```

- **Windows**: For virtual Xbox 360 gamepad emulation, install [ViGEmBus](https://github.com/nefarius/ViGEmBus/releases). Mouse & keyboard work out of the box.
- **Ubuntu / Kali Linux**: Run `./scripts/install-linux.sh` once to grant `/dev/uinput` permissions and install Bluetooth dependencies.

### 2. Mobile App (Android)

```bash
cd mobile
flutter pub get
flutter build apk --release
```

Install the generated APK on your Android phone, scan the QR Code displayed by the PC server (or plug in USB / pair via Bluetooth), and control your PC immediately.

---

## License

MIT License — see [LICENSE](LICENSE).
