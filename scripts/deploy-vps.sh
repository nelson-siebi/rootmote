#!/usr/bin/env bash
set -euo pipefail

echo "=== Deploiement RootMote Cloud Relay (VPS 2 Go RAM) ==="

sudo mkdir -p /opt/rootmote-relay
sudo cp rootmote-relay /opt/rootmote-relay/rootmote-relay
sudo chmod +x /opt/rootmote-relay/rootmote-relay

SECRET=$(openssl rand -hex 32)
sudo cp relay/rootmote-relay.service /etc/systemd/system/rootmote-relay.service
sudo sed -i "s/CHANGE_THIS_TO_A_LONG_RANDOM_SECRET/${SECRET}/g" /etc/systemd/system/rootmote-relay.service

sudo systemctl daemon-reload
sudo systemctl enable --now rootmote-relay
sudo systemctl status rootmote-relay --no-pager

echo ""
echo "✅ RootMote Relay actif sur 127.0.0.1:8090 (RAM plafonnee a 128 Mo, ~20 Mo reels)."
echo "👉 Exposez-le via Nginx/Caddy en HTTPS (reverse proxy / -> 127.0.0.1:8090 avec Upgrade WebSocket)."
