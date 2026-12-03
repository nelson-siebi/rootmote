#!/usr/bin/env bash
set -euo pipefail

echo "=== RootMote Setup for Ubuntu / Kali Linux ==="

# 1. Install system dependencies (uinput, adb, bluetooth, screen capture)
sudo apt-get update
sudo apt-get install -y adb bluez udev libxcb1 libxrandr2 libpipewire-0.3-0 libgbm1 wl-clipboard xclip

# 2. Load uinput kernel module now and at boot
sudo modprobe uinput || true
echo "uinput" | sudo tee /etc/modules-load.d/rootmote-uinput.conf >/dev/null

# 3. Grant current user non-root access to /dev/uinput
sudo tee /etc/udev/rules.d/99-rootmote-uinput.rules >/dev/null <<'EOF'
KERNEL=="uinput", MODE="0660", GROUP="input", OPTIONS+="static_node=uinput"
EOF

sudo usermod -aG input "$USER"
sudo udevadm control --reload-rules
sudo udevadm trigger

echo ""
echo "✅ Setup complete!"
echo "👉 Log out and log back in (or run 'newgrp input') so uinput permissions take effect."
echo "👉 Then start the server with: cd server && cargo run --release"
