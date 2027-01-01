#!/bin/bash
# Runs on the server as root (piped in by deploy.sh). Installs Godot if
# needed, syncs the staged project into /opt/shunt3d/game, imports it and
# (re)starts the systemd service.
set -euo pipefail
STAGE="${1:?stage dir}"
GODOT_VER="${GODOT_VER:-4.6.1}"
BASE=/opt/shunt3d

id -u shunt >/dev/null 2>&1 || useradd --system --home-dir "$BASE" --shell /usr/sbin/nologin shunt
mkdir -p "$BASE/bin" "$BASE/game"

if ! "$BASE/bin/godot" --version 2>/dev/null | grep -q "^${GODOT_VER}\."; then
	echo "Installing Godot ${GODOT_VER}..."
	tmp=$(mktemp -d)
	curl -fsSL -o "$tmp/godot.zip" \
		"https://github.com/godotengine/godot-builds/releases/download/${GODOT_VER}-stable/Godot_v${GODOT_VER}-stable_linux.x86_64.zip"
	unzip -o -q "$tmp/godot.zip" -d "$tmp"
	install -m 755 "$tmp/Godot_v${GODOT_VER}-stable_linux.x86_64" "$BASE/bin/godot"
	rm -rf "$tmp"
fi

rsync -a --delete --exclude .godot "$STAGE"/ "$BASE/game/"
install -m 644 "$BASE/game/deploy/shunt3d-server.service" /etc/systemd/system/shunt3d-server.service
chown -R shunt:shunt "$BASE"

echo "Importing project..."
sudo -u shunt HOME="$BASE" "$BASE/bin/godot" --headless --path "$BASE/game" --import >/dev/null 2>&1 || true
chown -R shunt:shunt "$BASE"

systemctl daemon-reload
systemctl enable shunt3d-server >/dev/null 2>&1
systemctl restart shunt3d-server
sleep 2
systemctl --no-pager --lines=6 status shunt3d-server || true
