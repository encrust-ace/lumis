import 'dart:math' as math;
import 'dart:typed_data';

import '../models/color.dart';
import '../models/scene.dart';
import 'audio_frame.dart';

/// Pure-Dart effect renderer producing packed RGB8 bytes (`length == pixelCount * 3`)
/// ready for DDP packetization or UI preview.
///
/// Mirrors the C ABI signature in `native/src/lib.rs` so rendering can later
/// switch cleanly to Rust FFI when `liblumis_dsp` is compiled.
class EffectRenderer {
  const EffectRenderer();

  Uint8List render({
    required EffectMode mode,
    required int pixelCount,
    required AudioMetrics audio,
    required RgbColor primaryColor,
    required int brightness,
    required double elapsedSeconds,
    Uint8List? outputBuffer,
  }) {
    final len = pixelCount * 3;
    final out = (outputBuffer != null && outputBuffer.length == len)
        ? outputBuffer
        : Uint8List(len);
    final master = (brightness.clamp(0, 255) / 255.0);

    switch (mode) {
      case EffectMode.off:
        out.fillRange(0, len, 0);
        return out;

      case EffectMode.solid:
        final r = (primaryColor.r * master).round();
        final g = (primaryColor.g * master).round();
        final b = (primaryColor.b * master).round();
        for (var i = 0; i < pixelCount; i++) {
          final o = i * 3;
          out[o] = r;
          out[o + 1] = g;
          out[o + 2] = b;
        }
        return out;

      case EffectMode.spectrum:
        final bandCount = audio.bands.length;
        for (var i = 0; i < pixelCount; i++) {
          final norm = pixelCount <= 1 ? 0.0 : i / (pixelCount - 1);
          final bandIndex =
              (norm * math.max(0, bandCount - 1)).floor().clamp(0, bandCount - 1);
          final level = bandCount == 0 ? 0.0 : audio.bands[bandIndex];
          final shift = (elapsedSeconds * 0.15 + norm) % 1.0;
          final c = _palette(shift, primaryColor).scaled(level * master);
          final o = i * 3;
          out[o] = c.r;
          out[o + 1] = c.g;
          out[o + 2] = c.b;
        }
        return out;

      case EffectMode.energyPulse:
        final pulse = (0.18 + audio.beat * 0.82).clamp(0.0, 1.0);
        final center = (pixelCount - 1) / 2.0;
        for (var i = 0; i < pixelCount; i++) {
          final dist = center <= 0 ? 0.0 : (i - center).abs() / center;
          final falloff = (1.0 - dist * (0.65 - audio.energy * 0.45)).clamp(0.0, 1.0);
          final c = primaryColor.scaled(pulse * falloff * master);
          final o = i * 3;
          out[o] = c.r;
          out[o + 1] = c.g;
          out[o + 2] = c.b;
        }
        return out;

      case EffectMode.vuMeter:
        final half = pixelCount / 2.0;
        final litHalf = audio.energy.clamp(0.0, 1.0) * half;
        for (var i = 0; i < pixelCount; i++) {
          final dist = (i + 0.5 - half).abs();
          final o = i * 3;
          if (dist <= litHalf) {
            final ratio = half <= 0 ? 0.0 : dist / half;
            final color = RgbColor.lerp(
              primaryColor,
              const RgbColor(255, 86, 72),
              ratio,
            ).scaled(master);
            out[o] = color.r;
            out[o + 1] = color.g;
            out[o + 2] = color.b;
          } else {
            out[o] = 0;
            out[o + 1] = 0;
            out[o + 2] = 0;
          }
        }
        return out;
    }
  }

  RgbColor _palette(double t, RgbColor primary) {
    final accentA = RgbColor(
      (255 - primary.r * 0.5).round().clamp(0, 255),
      (primary.g * 0.9 + 25).round().clamp(0, 255),
      (primary.b * 0.6 + 90).round().clamp(0, 255),
    );
    if (t < 0.5) {
      return RgbColor.lerp(primary, accentA, t * 2.0);
    }
    return RgbColor.lerp(accentA, primary, (t - 0.5) * 2.0);
  }
}
