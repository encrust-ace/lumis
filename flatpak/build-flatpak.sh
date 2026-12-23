#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

echo "1/3 Building Flutter Linux release bundle..."
flutter build linux --release

echo "2/3 Validating desktop entry and AppStream MetaInfo..."
desktop-file-validate linux/data/uk.encrustace.lumis.desktop
appstreamcli validate --no-net linux/data/uk.encrustace.lumis.metainfo.xml

if ! command -v flatpak-builder >/dev/null 2>&1; then
  echo ""
  echo "flatpak-builder is not installed. On Arch Linux run:"
  echo "  sudo pacman -S flatpak-builder"
  echo "Then re-run: ./flatpak/build-flatpak.sh"
  exit 1
fi

echo "3/3 Building Flatpak package..."
if ! flatpak info org.gnome.Sdk//51 >/dev/null 2>&1; then
  flatpak install -y flathub org.gnome.Sdk//51
fi
flatpak-builder --user --install --force-clean \
  build/flatpak-build \
  flatpak/uk.encrustace.lumis.yml

echo ""
echo "Done! Run with: flatpak run uk.encrustace.lumis"
