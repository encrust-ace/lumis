#!/usr/bin/env bash
set -euo pipefail

UUID="lumis@encrustace.uk"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEST="${XDG_DATA_HOME:-$HOME/.local/share}/gnome-shell/extensions/$UUID"

mkdir -p "$DEST"
cp "$SCRIPT_DIR/metadata.json" "$SCRIPT_DIR/extension.js" "$DEST/"

echo "Installed $UUID to $DEST"
echo "Log out and back in (Wayland), then run:"
echo "  gnome-extensions enable $UUID"
