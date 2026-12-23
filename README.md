# Lumis

**Local-first lighting controller, LedFx-grade audio-reactive streamer, and native Wayland monitor backlight sync for Linux and Android.**

App ID: `uk.encrustace.lumis`

Lumis gives you direct LAN control over **WLED**, **WiZ**, and **ESPHome** lights with **zero internet, cloud, or Home Assistant dependency** — acting both as a real-time LED streaming engine and an instant offline fallback controller.

---

## Features

- **Direct LAN Control (no cloud required)**
  - **WLED:** HTTP `/json/state` (power, brightness, RGB/CCT, live `/json/effects` list) + UDP/DDP v1 streaming on port `4048`.
  - **WiZ:** Direct local UDP `:38899` (`getPilot` / `setPilot`), built-in 32-scene catalog, short timeouts (`500–1000 ms`), and per-device concurrency limiting.
  - **ESPHome:** Optional local HTTP `web_server` fallback.
  - **LAN Scanner:** Broadcast discovery for WiZ bulbs and bounded-concurrency HTTP `/json/info` probing for WLED strips, deduplicated by IP and MAC.
- **Local-First Rooms & Backup**
  - Create, rename, and delete rooms; add, edit, remove, and drag-and-drop lights between rooms.
  - Atomic JSON persistence (Android `filesDir`, Linux `$XDG_DATA_HOME/lumis/`).
  - Strict, atomic **JSON Export / Import** (`Merge` or `Replace all`) with schema, protocol, port, pixel-count, and room-reference validation.
- **LedFx-Grade Effects Engine (Isolated Dart `Isolate`)**
  - **Music-Reactive:** `Scroll`, `Energy`, `Wavelength`, `Power`, `Bars`, `Beat Pulse` — with **Auto Boost (AGC)**, **Manual Boost**, **Noise Gate**, asymmetric attack/release filtering, and separable Gaussian blur.
  - **Plain / Ambient:** `Gradient Fade`, `Single Color`, `Off` (zero mic usage).
  - Multi-stop gradient LUTs (`Blade`, `Rainbow`, `Fire / Rust`, `Dancefloor`, `Plasma`, `Sunset`, `Ocean`, `Jungle`, `Viridis`).
  - **Android Live Mic:** Native `AudioRecord` + 256-pt FFT with automatic mic lifecycle and a foreground service (`LumisStreamService`) so streaming continues while the screen is locked.
- **Native Linux Monitor Backlight Sync (Wayland / PipeWire)**
  - Zero-Python C++ capture using `org.freedesktop.portal.ScreenCast` + PipeWire + GStreamer with `restore_token` persistence and clean `Session.Close()` on stop.
  - **Multi-zone Sync:** Monitor perimeter (`Right / Top / Left / Bottom`), vertical stand lights, distant horizontal desk/wall strips (with dynamic burst shockwaves), and room ambient wash.
  - Saturation-weighted color extraction, auto black-bar cropping, and hard scene-cut snapping.
  - **LAN Remote Toggle:** Built-in HTTP API (`:41880`) lets your Android phone remotely toggle desktop Monitor Sync over the same Wi-Fi.
- **Native Look & Feel**
  - Follows OS light/dark mode and system accent colors live (**GNOME/KDE XDG Portal** on Linux, **Material You** on Android 12+).
  - Restrained Pixel-style haptic feedback on Android.

---

## Distribution Targets

| Platform | Target | Status |
| --- | --- | --- |
| **Linux (x86_64)** | **Flathub** (`flatpak/uk.encrustace.lumis.yml`) | Packaging & AppStream validated |
| **Android** | **Google Play Store** (`uk.encrustace.lumis`) | APK / App Bundle ready |

---

## Repository Structure

```text
lib/
├── app/                   # Adaptive light/dark theme, system portal bridge, app shell
├── core/
│   ├── drivers/           # LightDriver, DDP packetizer, WLED, WiZ, ESPHome, LAN scanner
│   ├── engine/            # Isolate DSP worker, LedFx effects, gradients, Monitor Sync sampler, LAN remote
│   ├── haptics/           # Pixel-style HapticFeedback helper
│   └── models/            # Device, color, room, scene models
├── data/registry/         # Atomic JSON registry store & canonical SQLite schema (schema.sql)
└── features/
    ├── rooms/             # Rooms tabs, drag-to-move, CRUD dialogs, device effects
    ├── effects/           # Effects UI, live preview, Monitor Sync & remote toggle card
    └── diagnostics/       # System hub: quick actions, live telemetry, JSON backup/restore
linux/runner/              # Native C++ Wayland ScreenCast Portal + GStreamer + XDG theme portal
android/app/src/main/      # Native Kotlin AudioRecord FFT, foreground service, Material You accent, adaptive+monochrome icons
flatpak/                   # Flathub manifest, build script, submission notes
native/                    # Optional Rust DSP crate stub (liblumis_dsp)
test/                      # Unit and widget tests
```

---

## Building from Source

### Prerequisites
- Flutter SDK (`dart ^3.14.2`)
- **Linux:** `gtk3`, `gstreamer-1.0`, `gst-plugins-base`, `pipewire`, `gio-2.0`, `cmake`, `ninja`
- **Flatpak:** `flatpak`, `flatpak-builder` (`org.gnome.Platform//51`, `org.gnome.Sdk//51`)
- **Android:** Android SDK + JDK 17

### Development
```bash
flutter pub get
flutter analyze
flutter test

# Run on Linux
flutter run -d linux

# Run on Android
flutter run -d android
```

### Release Packages
```bash
# Linux release bundle
flutter build linux --release

# Flatpak (validates desktop entry + AppStream, builds & installs locally)
./flatpak/build-flatpak.sh
flatpak run uk.encrustace.lumis

# Android APK / split APKs / Play Store App Bundle
flutter build apk --release
flutter build apk --release --split-per-abi
flutter build appbundle --release
```

Convenience shortcuts are also defined under `scripts:` in [pubspec.yaml](pubspec.yaml) (compatible with `derry`).

---

## Flathub & Play Store Checklist

- **Flathub:** See [flatpak/README.md](flatpak/README.md) (replace the local `dir` source in `flatpak/uk.encrustace.lumis.yml` with a tagged release tarball + `sha256`, add hosted screenshots to `linux/data/uk.encrustace.lumis.metainfo.xml`, and run `flatpak-builder-lint`).
- **Google Play:** Configure release signing in `android/app/build.gradle.kts`, generate an `.aab` with `flutter build appbundle --release`, and include a privacy policy explaining local-only `RECORD_AUDIO` (never recorded or uploaded) and LAN network access.

---

## License

MIT — see `LICENSE` (add before publishing on GitHub).
