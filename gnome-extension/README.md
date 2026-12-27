# Lumis GNOME Quick Settings Extension

Adds a native **Lumis** Quick Settings pill (just like *Dark Style* and *Network*) for GNOME Shell 45–51 with zero background polling.

## Features
- **Click pill:** Start / Stop Monitor Sync (or launch Lumis if offline).
- **Expand menu (`>`):** Switch **Subtle / Moderate / High / Intense** intensity, or click **Open Lumis**.
- Talks directly to Lumis's local API (`127.0.0.1:41880`) only when you open Quick Settings.

## Install
```bash
chmod +x gnome-extension/install.sh
./gnome-extension/install.sh
```

Log out and back in (required on Wayland), then enable it:
```bash
gnome-extensions enable lumis@encrustace.uk
```

## Uninstall
```bash
gnome-extensions disable lumis@encrustace.uk
rm -rf ~/.local/share/gnome-shell/extensions/lumis@encrustace.uk
```
Log out and back in to clear it from GNOME Shell completely.
