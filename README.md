<p align="center">
  <img src="linux/data/icons/hicolor/256x256/apps/uk.encrustace.lumis.png" width="96" height="96" alt="Lumis Logo" />
</p>

<h1 align="center">Lumis</h1>

<p align="center">
  <strong>Focused Home Assistant companion for WLED &amp; ESPHome: audio-reactive LED streaming (DDP, DRGB, E1.31), native Wayland monitor backlight sync, and PIN-paired Linux desktop remote.</strong>
</p>

<p align="center">
  <a href="https://github.com/encrust-ace/lumis/releases"><img src="https://img.shields.io/badge/version-1.0.2-blue?style=flat-square" alt="Version 1.0.2" /></a>
  <img src="https://img.shields.io/badge/platform-Linux%20%7C%20Android-informational?style=flat-square" alt="Platform: Linux | Android" />
  <img src="https://img.shields.io/badge/built%20with-Flutter-02569B?style=flat-square&logo=flutter&logoColor=white" alt="Built with Flutter" />
  <a href="https://play.google.com/store/apps/details?id=uk.encrustace.lumis"><img src="https://img.shields.io/badge/Google%20Play-Lumis-34A853?style=flat-square&logo=googleplay&logoColor=white" alt="Get it on Google Play" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green?style=flat-square" alt="License: MIT" /></a>
</p>

<p align="center">
  <a href="#features">Features</a> •
  <a href="#supported-protocols">Protocols</a> •
  <a href="#installation">Installation</a> •
  <a href="#building-from-source">Building</a> •
  <a href="#privacy">Privacy</a> •
  <a href="#contributing">Contributing</a>
</p>

---

<p align="center">
  <img src="docs/images/feature-graphic-1024x500.png" width="100%" alt="Lumis — WLED & ESPHome DDP sync and Linux desktop remote" />
</p>

Lumis is a lean, local-first **Home Assistant companion** focused on what HA doesn't do well: **real-time LED streaming** (**DDP**, **WLED Realtime DRGB**, and **E1.31 / sACN**), **audio-reactive effects**, **native Wayland monitor backlight sync**, and a **PIN-paired Linux desktop remote** — with zero cloud, zero accounts, and zero ads.

## Screenshots

### Linux Desktop (Wayland / PipeWire)
| Effects (Audio) | Monitor Backlight Sync |
| :---: | :---: |
| <img src="docs/images/desktop-effects-audio.png" alt="Linux Effects Audio tab" /> | <img src="docs/images/desktop-monitor-sync.png" alt="Linux Monitor Backlight Sync" /> |
| **Remote (PIN-Paired Multi-Phone)** | **System & Devices (WLED + ESPHome DDP)** |
| <img src="docs/images/desktop-remote.png" alt="Linux Remote pairing & shared folder" /> | <img src="docs/images/desktop-system.png" alt="Linux System & Devices" /> |

### Android (3-Tab Home Assistant Companion)
| Effects (Audio) | Effects (Live DDP) | Monitor Sync | Remote | System |
| :---: | :---: | :---: | :---: | :---: |
| <img src="docs/images/android-effects-audio.jpeg" alt="Audio-Reactive Effects" /> | <img src="docs/images/android-effects-live.jpeg" alt="Live DDP Streaming at 30.7 FPS" /> | <img src="docs/images/android-monitor-sync.jpeg" alt="Desktop Monitor Sync Remote" /> | <img src="docs/images/android-remote.jpeg" alt="Desktop Remote Trackpad & Media" /> | <img src="docs/images/android-system.jpeg" alt="System & Devices" /> |

## Features

### Device Management & Local-First Backup
- **3-tab focused layout:** **Effects** (`Audio` | `Video`) · **Remote** · **System**.
- **System → Devices:** Scan LAN for **WLED** (`/json/info`) and **ESPHome** (`web_server:`), add/edit manually (IP, pixel count, streaming protocol: **DDP** / **DRGB** / **E1.31** with start universe), check reachability/RTT, and delete with confirmation.
- **Automatic ESPHome REST path discovery:** manually added ESPHome nodes auto-resolve their `light/<slug>` path from `/events`.
- **Automatic two-way paired LAN sync:** device names, IPs, pixel counts, streaming protocol/universe, custom gradients, and live state sync instantly between paired desktop and Android peers over `:41881/api/remote/events` SSE (zero polling).
- **Native JSON Backup & Restore:** **Save file** (`lumis-backup.json`) and **Choose file** (using Android's Storage Access Framework with zero storage permissions and native GTK dialogs on Linux) plus Copy/Paste — strictly `devices`, `effectSettings`, and `monitorSync`.

### Audio & Video Effects (Persisted Split Tabs + Isolated Engines)
- **Effects** is split into persisted **Audio** and **Video** tabs (remembers your last tab) with automatic **Video Sync priority** so Audio pauses cleanly on any strip actively driven by Video Sync.
- All audio frame pacing, effect math, smoothing, and UDP packetization run in a dedicated Dart `Isolate` (never on the UI thread).
- **4 Distinct Music-Reactive Effects:** `Scroll` (traveling gradient waves), `Energy` (center-out VU bass meter with peak-hold dot), `Spectrum` (high-contrast bass → mid → high equalizer gradient), and `Pulse` (whole-strip cohesive beat flash) — powered by **bass-band spectral flux** beat detection, **Auto Boost (AGC)**, **Manual Boost**, **Noise Gate**, gentle `1.12` Gamma LUT, zero silence bleed, zero white-out, and **Reset defaults**.
- **Plain / Ambient:** `Gradient Fade`, `Single Color`, `Off` (microphone stays off).
- Precomputed 256-entry gradient LUTs: `Blade`, `Rainbow`, `Fire / Rust`, `Dancefloor`, `Plasma`, `Sunset`, `Ocean`, `Jungle`, `Viridis` — plus **multiple named custom gradients** (2–6 color stops, HSV sliders, reverse/shuffle) exported in backups and synced across paired devices.
- **Android & Linux Live Mic:** Raw `AudioSource.UNPROCESSED` 256-pt FFT on Android (30 ms peak-hold) with a foreground service (`LumisStreamService` with **Stop** action) for lock-screen streaming, plus native GStreamer mic capture on Linux (auto-disabled when no mic is detected).

### Native Wayland Monitor Backlight Sync (Linux)
- Built in C++ with `org.freedesktop.portal.ScreenCast`, PipeWire, and GStreamer — no Python runtime required.
- Rate-limits frames *before* scaling/converting with a leaky queue + frame-drop gate and a dedicated processing/UDP isolate (`lumis-monitor-sync`).
- Persists `restore_token` to skip repeated screen-share prompts, and cleanly calls `Session.Close()` on stop.
- **Multi-Zone Sync & Dynamic Preview:** Monitor perimeter (`Right / Top / Left / Bottom`, default `100%` bottom coverage), vertical stand lights, distant horizontal desk/wall strips (with dynamic burst shockwaves), and room ambient wash — rendered live in a responsive setup preview.
- **Ambilight-Style Controls:** One-tap **Subtle / Moderate / High / Intense** intensity presets, **30 FPS** default/max cap, **time-based (`dt`) smoothing**, **anti-flicker deadband hysteresis**, **256-entry Gamma LUT**, **black-bar consistency lock**, and **Reset defaults**.
- **Full Phone Remote Control (`:41880`):** Android can start/stop Monitor Sync and configure *all* desktop settings remotely with instant two-way **SSE live sync** (`GET /api/monitor-sync/events`).

### Desktop Remote Tab (`:41881` — Multi-Phone, PIN-Paired)
- **6-Digit PIN Pairing:** Hidden by default; tap **`+ Pair`** on desktop to pair one or more phones, each with its own unique bearer token. Unpairing one phone never disconnects others.
- **Two-Way Clipboard Sharing:** One-tap **Send to PC** / **Get from PC** (zero background polling).
- **Two-Way File Explorer:** Browse folders, create folders, delete files/empty folders, download to phone `Downloads`, and upload any file from phone — strictly scoped to your chosen **Shared Folder** (`Choose folder…` native dialog) with path-traversal protection and streaming disk I/O.
- **Trackpad & Live Virtual Keyboard:** Smooth touch trackpad (drag to move, tap = left click, hold = right click, haptic scroll strip) plus a live keystroke-by-keystroke keyboard (no Send box) powered natively on Wayland via `org.freedesktop.portal.RemoteDesktop` (with automatic reconnect after screen unlock).
- **Volume & PC Media Controls:** Desktop Volume/Mute (via `wpctl` with evdev fallback) plus live MPRIS media controls pushed over local SSE (`GET /api/remote/events`) — only enabled when media is actively `Playing` or `Paused` (idle browser tabs are ignored).
- **Single Dynamic Android Notification:** One context-aware notification with zero idle clutter — **Stop** for active audio/effect streaming, **Stop Sync** (+ **Play/Pause** / **Next**) for desktop Screen Sync, and **Prev** / **Play/Pause** / **Next** with live track title and artist when PC media is active.
- **Instant Live Presence:** Real-time Online/Offline status via SSE disconnect detection and a lightweight UDP discovery beacon (`:41882`) — zero polling timers.

### Native OS Integration
- Follows system light/dark mode and accent colors live (**XDG Desktop Portal** on GNOME/KDE/Wayland, **Material You** on Android 12+).
- Optional **GNOME Quick Settings extension** (`gnome-extension/lumis@encrustace.uk`) for native *Dark Style*-style toggle & intensity menu (GNOME 45–51).
- Restrained Pixel-style haptic feedback on Android.
- Adaptive + monochrome themed launcher icons for Android (Pixel Launcher, Samsung One UI, etc.).

## Supported Protocols

| Protocol | Real-Time Streaming | Status / Control | Discovery |
| --- | --- | --- | --- |
| **WLED** | UDP/DDP v1 (`:4048`, RGB/RGBW) | HTTP `/json/state` & `/json/effects` | HTTP `/json/info` scan |
| **ESPHome** | DDP v1 (`:4048`), WLED Realtime DRGB (`:21324`), or E1.31 / sACN (`:5568`, multi-universe) | HTTP `web_server` (`light/<slug>`) | HTTP scan (`web_server:` required) |

## Installation

- **Android (Google Play):** [Get Lumis on Google Play](https://play.google.com/store/apps/details?id=uk.encrustace.lumis) (`uk.encrustace.lumis`).
- **Linux (Flatpak / Flathub):** Coming soon — manifest ready at [`flatpak/uk.encrustace.lumis.yml`](flatpak/uk.encrustace.lumis.yml).

Until store listings are live, build locally using the steps below.

## Building from Source

### Prerequisites
- [Flutter SDK](https://docs.flutter.dev/get-started/install) (Dart `^3.14.2`)
- **Linux:** `gtk3`, `gstreamer-1.0`, `gst-plugins-base`, `pipewire`, `gio-2.0`, `cmake`, `ninja`
- **Flatpak:** `flatpak`, `flatpak-builder` (`org.gnome.Platform//51`, `org.gnome.Sdk//51`)
- **Android:** Android SDK, JDK 17

### Development
```bash
git clone https://github.com/encrust-ace/lumis.git
cd lumis
flutter pub get

flutter analyze
flutter test

# Run on Linux desktop
flutter run -d linux

# Run on Android device or emulator
flutter run -d android
```

### Release Builds
```bash
# Linux release bundle
flutter build linux --release

# Flatpak (validates desktop entry & AppStream, builds and installs locally)
./flatpak/build-flatpak.sh
flatpak run uk.encrustace.lumis

# Android APK
flutter build apk --release

# Android split APKs (smaller per-ABI files)
flutter build apk --release --split-per-abi

# Android App Bundle (Google Play)
flutter build appbundle --release
```

## Project Layout

```text
lib/
├── app/                 # Adaptive theming, OS portal bridge, responsive shell
├── core/
│   ├── drivers/         # LightDriver, DDP/DRGB/E1.31 encoders, WLED, ESPHome, LAN scanner
│   ├── engine/          # DSP Isolate, audio effects, gradients, Monitor Sync sampler, LAN remote
│   ├── haptics/         # Platform haptic feedback helper
│   └── models/          # Color, device, and effect models
├── data/registry/       # Atomic JSON store & canonical SQLite schema (schema.sql)
└── features/
    ├── lights/          # Device controller, CRUD dialogs, Monitor Sync controller
    ├── effects/         # Audio/Video tabs, custom gradient editor, Monitor Sync & remote config
    ├── remote/          # PIN pairing, clipboard, file explorer, trackpad & live keyboard
    └── diagnostics/     # System hub: quick actions, telemetry, JSON backup/restore
linux/runner/            # C++ ScreenCast Portal, RemoteDesktop input & XDG theme portal
gnome-extension/         # Optional GNOME Shell 45–51 Quick Settings extension
android/app/src/main/    # Kotlin AudioRecord FFT, file picker, foreground service & icons
flatpak/                 # Flatpak/Flathub manifest and build script
native/                  # Optional Rust DSP crate stub (liblumis_dsp)
test/                    # Unit and widget tests
```

## Privacy

Lumis is **offline-first** and has no analytics, telemetry, or cloud backend:
- **Microphone (`RECORD_AUDIO`):** Only activated when a music-reactive effect is running on Android. Audio is processed in memory via FFT and never recorded, saved, or uploaded.
- **Local Network:** Used exclusively to communicate directly with lights and your paired desktop Lumis instance on your LAN.
- **Clipboard, Files & Remote Input (`Remote` tab):** Protected by 6-digit PIN pairing and per-device tokens. Clipboard and file transfers happen strictly on demand inside your chosen desktop shared folder; remote cursor/keyboard input uses Wayland's `RemoteDesktop` portal with explicit user permission.
- **Notifications & Media Metadata:** On Android, a single dynamic notification appears only while audio streaming, Screen Sync, or active PC media playback (`Playing`/`Paused`) is running. Track title and artist are pushed over your local LAN only and never stored or sent to any external server.

## Contributing

Contributions, bug reports, and protocol improvements are welcome!
1. Fork the repository and create a feature branch.
2. Run `flutter analyze` and `flutter test` before opening a pull request.
3. Keep network sockets, UDP pacing, and DSP math isolated from Flutter widget trees.

See [`flatpak/README.md`](flatpak/README.md) for Flathub packaging and submission details.

## License

Licensed under the [MIT License](LICENSE).
