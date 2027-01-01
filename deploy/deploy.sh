#!/bin/sh
# Deploy the dedicated server to a Linux host you can ssh into with sudo.
#   deploy/deploy.sh [user@host]      (default: rabiensoftware.com)
# Stages the project in ~/shunt3d-stage on the host, then runs
# remote_setup.sh as root to install Godot, sync to /opt/shunt3d and
# restart the shunt3d-server systemd unit (UDP 7777).
set -eu
HOST="${1:-rabiensoftware.com}"
HERE="$(cd "$(dirname "$0")/.." && pwd)"
echo "Syncing to $HOST..."
rsync -az --delete \
	--exclude .git --exclude .godot --exclude .DS_Store --exclude '*.import' --exclude export --exclude .godot-ci --exclude bin --exclude installer --exclude docs \
	"$HERE"/ "$HOST":shunt3d-stage/
ssh "$HOST" 'sudo bash -s "$HOME/shunt3d-stage"' < "$HERE/deploy/remote_setup.sh"
