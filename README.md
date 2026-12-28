<p align="center">
  <img src="linux/data/icons/hicolor/256x256/apps/uk.encrustace.lumis.png" width="96" height="96" alt="Lumis Logo" />
</p>

<h1 align="center">Lumis</h1>

<p align="center">
  <strong>Local-first lighting controller, audio-reactive LED streamer, and native Wayland monitor backlight sync for Linux and Android.</strong>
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
  <img src="docs/images/feature-graphic-1024x500.png" width="100%" alt="Lumis — Local-first WLED, WiZ & ESPHome control" />
</p>

Lumis gives you direct LAN control over **WLED**, **WiZ**, and **ESPHome** lights with **zero cloud, account, or Home Assistant dependency**. It acts both as a real-time LED streaming engine (replacing Python scripts and heavy web UIs) and an instant offline fallback controller when your homelab is down.

## Screenshots

### Linux Desktop (Wayland / PipeWire)
| Live Monitor Backlight Sync | Rooms & Direct LAN Control |
| :---: | :---: |
| <img src="docs/images/effects-4.png" alt="Live Monitor Backlight Sync" /> | <img src="docs/images/rooms.png" alt="Rooms view" /> |
| **Perimeter & Sync Tuning** | **Audio-Reactive & Auto Boost (AGC)** |
| <img src="docs/images/effects-2.png" alt="Sync tuning" /> | <img src="docs/images/effects-3.png" alt="Audio gain & targets" /> |
| **System Hub & Telemetry** | **LAN Auto-Discovery** |
| <img src="docs/images/system.png" alt="System hub" /> | <img src="docs/images/scan-devices.png" alt="Scan LAN" /> |

### Android
| Rooms | Music-Reactive | Sync Remote | System Hub |
| :---: | :---: | :---: | :---: |
| <img src="docs/images/screenshot-1-rooms.png" alt="Android Rooms" /> | <img src="docs/images/screenshot-2-effects.png" alt="Android Effects" /> | <img src="docs/images/screenshot-3-monitor-sync.png" alt="Android Monitor Sync Remote" /> | <img src="docs/images/screenshot-4-system.png" alt="Android System Hub" /> |

## Features

### Direct LAN Control
- **WLED** — HTTP `/json/state` (power, brightness, RGB/CCT, live `/json/effects` list) and real-time UDP/DDP v1 streaming (`:4048`).
- **WiZ** — Direct local UDP `:38899` (`getPilot` / `setPilot`), built-in 32-scene catalog, short timeouts, and per-device concurrency limiting.
- **ESPHome** — Optional local HTTP `web_server` fallback (requires `web_server:` enabled in ESPHome YAML).
- **LAN Discovery** — WiZ UDP broadcast scanning and bounded-concurrency HTTP probing for WLED (`/json/info`) and ESPHome (`web_server:` on port `80`), deduplicated by IP and MAC.

### Lights & Local-First Backup
- Clean **Lights** tab with room chips, compact room power/menu bar, live device names across Monitor Sync, and `⋮ → Move to room…`.
- Create, rename, and delete rooms; add, edit, and remove lights.
- Live status probed on launch, resume, tab switch, and pull-to-refresh (zero background polling timers).
- Atomic local JSON persistence (`filesDir` on Android, `$XDG_DATA_HOME/lumis/` on Linux).
- Full **JSON Export / Import** (`Merge` or `Replace all`) covering rooms, devices, scenes, effect tuning, and Monitor Sync configs — with strict atomic validation before committing.

### Audio & Video Effects (Persisted Split Tabs + Isolated Engines)
- **Effects** is split into persisted **Audio** and **Video** tabs (remembers your last tab) with automatic **Video Sync priority** so Audio pauses cleanly on any strip actively driven by Video Sync.
- All audio frame pacing, effect math, smoothing, and UDP packetization run in a dedicated Dart `Isolate` (never on the UI thread).
- **Music-Reactive:** `Scroll`, `Energy`, `Wavelength`, `Power`, `Bars`, `Beat Pulse` — with **Auto Boost (AGC)**, **Manual Boost**, **Noise Gate**, asymmetric attack/release filters, density-aware separable Gaussian blur (smooth across WS2811 grouped strips and high-density WS2812 strips), and **Reset defaults**.
- **Plain / Ambient:** `Gradient Fade`, `Single Color`, `Off` (microphone stays off).
- Precomputed 256-entry gradient LUTs: `Blade`, `Rainbow`, `Fire / Rust`, `Dancefloor`, `Plasma`, `Sunset`, `Ocean`, `Jungle`, `Viridis`.
- **Android & Linux Live Mic:** Raw `AudioSource.UNPROCESSED` 256-pt FFT on Android (30 ms peak-hold) with a foreground service (`LumisStreamService` with **Stop** and **All Off** actions) for lock-screen streaming, plus native GStreamer mic capture on Linux (auto-disabled when no mic is detected).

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
- **Volume & PC Media Controls:** Desktop Volume/Mute (via `wpctl` with evdev fallback) plus live MPRIS media controls (only enabled when media is actively `Playing` or `Paused` — idle browser tabs are ignored).
- **Live Android Notifications:** Automatic context-aware notifications with zero idle clutter — **Stop** / **All Off** for active streaming, **Stop Sync** / **All Off** for desktop Screen Sync, and a native Android `MediaStyle` player card showing track title, artist, and thumbnail with Previous / Play-Pause / Next controls.
- **Instant Live Presence:** Real-time Online/Offline status via SSE disconnect detection and a lightweight UDP discovery beacon (`:41882`) — zero polling timers.

### Native OS Integration
- Follows system light/dark mode and accent colors live (**XDG Desktop Portal** on GNOME/KDE/Wayland, **Material You** on Android 12+).
- Optional **GNOME Quick Settings extension** (`gnome-extension/lumis@encrustace.uk`) for native *Dark Style*-style toggle & intensity menu (GNOME 45–51).
- Restrained Pixel-style haptic feedback on Android.
- Adaptive + monochrome themed launcher icons for Android (Pixel Launcher, Samsung One UI, etc.).

## Supported Protocols

| Protocol | Control | Real-Time Streaming | Discovery |
| --- | --- | --- | --- |
| **WLED** | HTTP `/json/state` | UDP/DDP v1 (`:4048`) | HTTP `/json/info` scan |
| **WiZ** | UDP JSON (`:38899`) | Throttled UDP (`~8 Hz`) | UDP broadcast |
| **ESPHome** | HTTP `web_server` | — | HTTP scan (`web_server:` required) |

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
│   ├── drivers/         # LightDriver, DDP framer, WLED, WiZ, ESPHome, LAN scanner
│   ├── engine/          # DSP Isolate, LedFx effects, gradients, Monitor Sync sampler, LAN remote
│   ├── haptics/         # Platform haptic feedback helper
│   └── models/          # Color, device, room, and scene models
├── data/registry/       # Atomic JSON store & canonical SQLite schema (schema.sql)
└── features/
    ├── lights/          # Lights tab, room chips, CRUD dialogs, device effects
    ├── effects/         # Audio/Video tabs, strip preview, Monitor Sync & remote config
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
- **Notifications & Media Metadata:** On Android, notifications only appear while audio streaming, Screen Sync, or active PC media playback (`Playing`/`Paused`) is running. Track thumbnails from public `http(s)://` URLs are fetched ephemerally in memory solely for the local `MediaStyle` card and are never stored or shared.

## Contributing

Contributions, bug reports, and protocol improvements are welcome!
1. Fork the repository and create a feature branch.
2. Run `flutter analyze` and `flutter test` before opening a pull request.
3. Keep network sockets, UDP pacing, and DSP math isolated from Flutter widget trees.

See [`flatpak/README.md`](flatpak/README.md) for Flathub packaging and submission details.

## License

Licensed under the [MIT License](LICENSE).
