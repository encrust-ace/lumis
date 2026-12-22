import 'package:flutter/services.dart';

/// Pixel-style, restrained haptic feedback helper.
///
/// Uses Flutter's platform `HapticFeedback` (which maps to native Android LRA
/// waveforms like `CLOCK_TICK` / `CONTEXT_CLICK` on Pixel devices) and is a
/// safe no-op on platforms without a haptic engine (such as Linux desktop).
class LumisHaptics {
  const LumisHaptics._();

  static int _lastBrightnessBucket = -1;
  static int _lastFpsStep = -1;

  /// Subtle tick for tabs, chips, swatches, and pickers.
  static void tick() => HapticFeedback.selectionClick();

  /// Crisp light click for switches and toggles.
  static void toggle() => HapticFeedback.lightImpact();

  /// Confident thump when saving, adding, moving, or dropping a device.
  static void confirm() => HapticFeedback.mediumImpact();

  /// Stronger pulse for destructive removals/deletions.
  static void destructive() => HapticFeedback.heavyImpact();

  /// Subtle start-of-drag feedback when grabbing a device handle.
  static void grab() => HapticFeedback.selectionClick();

  /// Fires a crisp detent tick when brightness crosses a 10% step (0, 10, ..., 100%).
  static void brightnessDetent(int brightness) {
    final bucket = (brightness.clamp(0, 255) / 25.5).round();
    if (bucket != _lastBrightnessBucket) {
      _lastBrightnessBucket = bucket;
      if (bucket == 0 || bucket == 10) {
        HapticFeedback.lightImpact();
      } else {
        HapticFeedback.selectionClick();
      }
    }
  }

  /// Fires a crisp detent tick when FPS slider snaps to a new step.
  static void fpsDetent(int fps) {
    if (fps != _lastFpsStep) {
      _lastFpsStep = fps;
      HapticFeedback.selectionClick();
    }
  }
}
