# `lumis_dsp` Native FFI Crate (Stub)

Optional shared Rust library providing C ABI hooks for high-throughput FFT analysis, audio-reactive effect rendering, and DDP packetization.

When compiled and bundled (`liblumis_dsp.so`), `lib/core/engine/native_dsp.dart` detects it via `dart:ffi`. Otherwise, the background Dart `Isolate` seamlessly falls back to pure-Dart rendering in `lib/core/engine/effects.dart`.

## Planned Native Integrations
- **Linux (Arch/Wayland/PipeWire):** `pipewire` monitor stream capture → windowing → FFT → beat detector.
- **Android:** Optional JNI/NDK `AudioRecord` mic capture (never relying on restricted system-audio capture).
- **DDP Packing:** Zero-copy MTU-safe packet writer targeting UDP port `4048`.

## Build
```bash
# Linux
cargo build --release --manifest-path native/Cargo.toml
# Produces native/target/release/liblumis_dsp.so
```
