import 'dart:math' as math;
import 'dart:typed_data';

import '../models/color.dart';
import '../models/scene.dart';
import 'audio_frame.dart';
import 'gradients.dart';

/// Tuning parameters shared across all audio-reactive effects.
class EffectParams {
  const EffectParams({
    this.gradientId = 'blade',
    this.mirror = true,
    this.blur = 1.1,
    this.decay = 0.78,
    this.speed = 1.0,
  });

  final String gradientId;
  final bool mirror;

  /// Spatial Gaussian blur radius (0.0 = sharp, 3.0 = ultra smooth liquid).
  final double blur;

  /// Temporal persistence factor (0.0 = instant, 0.96 = long silky trail).
  final double decay;

  /// Scroll / gradient drift speed multiplier (0.2..3.0).
  final double speed;
}

/// Stateful per-strip DSP renderer.
///
/// Four distinct, high-contrast audio-reactive effects:
/// - **Scroll**: gradient-colored traveling waves shooting outward.
/// - **Energy**: center-out bass meter with peak-hold dot & beat flash.
/// - **Spectrum**: crisp bass → mid → high frequency gradient.
/// - **Pulse**: whole-strip beat flash with silky decay.
class EffectRenderer {
  EffectRenderer();

  Float32List _work = Float32List(0);
  Float32List _temp = Float32List(0);
  Float32List _scrollBuf = Float32List(0);
  Float32List _smoothBands = Float32List(16);

  double _smoothBass = 0;
  double _smoothMid = 0;
  double _smoothHigh = 0;
  double _smoothEnergy = 0;
  double _smoothBeat = 0;
  double _peakHold = 0;
  double _scrollAccum = 0;
  double _lastElapsed = -1;

  // Single gentle Gamma LUT (1.12) — keeps rich color without crushing mids.
  static final Float32List _gammaLut = () {
    final lut = Float32List(256);
    for (var i = 0; i < 256; i++) {
      lut[i] = math.pow(i / 255.0, 1.12).toDouble() * 255.0;
    }
    return lut;
  }();

  void _ensureBuffers(int pixelCount) {
    final len = pixelCount * 3;
    if (_work.length != len) {
      _work = Float32List(len);
      _temp = Float32List(len);
      _scrollBuf = Float32List(len);
    }
  }

  /// Asymmetric exponential filter: fast attack on transients, silky decay.
  static double _expFilter(double prev, double next, double attack, double decay) {
    final alpha = next > prev ? attack : decay;
    return prev + (next - prev) * alpha;
  }

  Uint8List render({
    required EffectMode mode,
    required int pixelCount,
    required AudioMetrics audio,
    required RgbColor primaryColor,
    required int brightness,
    required double elapsedSeconds,
    EffectParams params = const EffectParams(),
    Uint8List? outputBuffer,
  }) {
    final len = pixelCount * 3;
    final out = (outputBuffer != null && outputBuffer.length == len)
        ? outputBuffer
        : Uint8List(len);
    if (pixelCount <= 0) return out;

    _ensureBuffers(pixelCount);

    final dt = _lastElapsed < 0
        ? (1.0 / 30.0)
        : (elapsedSeconds - _lastElapsed).clamp(0.005, 0.2);
    _lastElapsed = elapsedSeconds;

    // 1. Update smoothed mel bands & Bass / Mid / High energies.
    final bandCount = audio.bands.length;
    if (_smoothBands.length != bandCount && bandCount > 0) {
      _smoothBands = Float32List(bandCount);
    }
    final decayAlpha = (1.0 - params.decay.clamp(0.0, 0.96)).clamp(0.06, 0.65);
    const attackAlpha = 0.90;

    double bassSum = 0, midSum = 0, highSum = 0;
    int bassN = 0, midN = 0, highN = 0;
    for (var i = 0; i < bandCount; i++) {
      final raw = audio.bands[i].clamp(0.0, 1.0);
      final sm = _expFilter(_smoothBands[i], raw, attackAlpha, decayAlpha);
      _smoothBands[i] = sm;
      final pos = bandCount <= 1 ? 0.0 : i / (bandCount - 1);
      if (pos < 0.28) {
        bassSum += sm;
        bassN++;
      } else if (pos < 0.68) {
        midSum += sm;
        midN++;
      } else {
        highSum += sm;
        highN++;
      }
    }
    final rawBass = bassN > 0 ? bassSum / bassN : audio.energy;
    final rawMid = midN > 0 ? midSum / midN : audio.energy;
    final rawHigh = highN > 0 ? highSum / highN : audio.energy;

    _smoothBass = _expFilter(_smoothBass, rawBass, 0.92, decayAlpha);
    _smoothMid = _expFilter(_smoothMid, rawMid, 0.88, decayAlpha);
    _smoothHigh = _expFilter(_smoothHigh, rawHigh, 0.92, decayAlpha * 1.15);
    _smoothEnergy = _expFilter(_smoothEnergy, audio.energy, 0.90, decayAlpha);
    _smoothBeat = _expFilter(
      _smoothBeat,
      audio.beat,
      0.96,
      (decayAlpha * 0.9).clamp(0.08, 0.5),
    );

    // Peak-hold tracker with smooth gravity drop for Energy VU meter.
    final meterTarget = math.max(_smoothBass * 1.15, _smoothEnergy).clamp(0.0, 1.0);
    if (meterTarget >= _peakHold) {
      _peakHold = meterTarget;
    } else {
      _peakHold = math.max(0.0, _peakHold - dt * 0.65);
    }

    final gradient = LedFxGradients.byId(params.gradientId);
    final master = brightness.clamp(0, 255) / 255.0;

    // 2. Render active effect into floating-point `_work` buffer (0..255).
    switch (mode) {
      case EffectMode.off:
        _work.fillRange(0, len, 0);
        _scrollBuf.fillRange(0, len, 0);
        break;

      case EffectMode.solid:
        final r = primaryColor.r.toDouble();
        final g = primaryColor.g.toDouble();
        final b = primaryColor.b.toDouble();
        for (var i = 0; i < pixelCount; i++) {
          final o = i * 3;
          _work[o] = r;
          _work[o + 1] = g;
          _work[o + 2] = b;
        }
        break;

      case EffectMode.scroll:
        _renderScroll(pixelCount, gradient, params, elapsedSeconds);
        break;

      case EffectMode.energy:
        _renderEnergy(pixelCount, gradient, params, elapsedSeconds);
        break;

      case EffectMode.wavelength:
        _renderSpectrum(pixelCount, gradient, params, elapsedSeconds);
        break;

      case EffectMode.beatPulse:
        _renderPulse(pixelCount, gradient, params, elapsedSeconds);
        break;

      case EffectMode.fade:
        _renderFade(pixelCount, gradient, params, elapsedSeconds);
        break;
    }

    // 3. Apply gentle density-scaled Gaussian blur (keeps Pulse/Scroll silky).
    if (mode != EffectMode.off &&
        mode != EffectMode.wavelength &&
        params.blur > 0.1 &&
        pixelCount >= 3) {
      _gaussianBlur1D(pixelCount, params.blur.clamp(0.0, 3.0));
    }

    // 4. Mirror symmetry for full-length modes.
    if (params.mirror &&
        (mode == EffectMode.wavelength || mode == EffectMode.fade)) {
      _applyMirror(pixelCount);
    }

    // 5. Quantize with master brightness & single gentle Gamma LUT.
    for (var i = 0; i < len; i++) {
      final idx = _work[i].round().clamp(0, 255);
      out[i] = (_gammaLut[idx] * master).round().clamp(0, 255);
    }

    return out;
  }

  /// **Scroll** (LedFx-inspired): rich gradient-colored waves shooting outward
  /// from center on every beat, with crisp decay so kicks stay distinct and
  /// never wash out to white.
  void _renderScroll(
    int n,
    LedFxGradient gradient,
    EffectParams params,
    double t,
  ) {
    final len = n * 3;
    // Much punchier decay (0.80..0.94) so consecutive beats have dark valleys.
    final fade = (0.78 + params.decay * 0.15).clamp(0.76, 0.93);
    final lenScale = (n / 60.0).clamp(0.35, 3.0);
    _scrollAccum += (0.55 + _smoothEnergy * 1.55 + _smoothBeat * 0.8) *
        params.speed *
        lenScale;
    final shift = _scrollAccum.floor();
    _scrollAccum -= shift;

    if (shift > 0) {
      final step = shift.clamp(1, math.max(1, n ~/ 3)).toInt();
      if (params.mirror) {
        final half = n ~/ 2;
        for (var i = n - 1; i >= half + step; i--) {
          final dst = i * 3;
          final src = (i - step) * 3;
          _scrollBuf[dst] = _scrollBuf[src] * fade;
          _scrollBuf[dst + 1] = _scrollBuf[src + 1] * fade;
          _scrollBuf[dst + 2] = _scrollBuf[src + 2] * fade;
        }
        for (var i = 0; i < half - step; i++) {
          final dst = i * 3;
          final src = (i + step) * 3;
          _scrollBuf[dst] = _scrollBuf[src] * fade;
          _scrollBuf[dst + 1] = _scrollBuf[src + 1] * fade;
          _scrollBuf[dst + 2] = _scrollBuf[src + 2] * fade;
        }
        for (var i = math.max(0, half - step); i < math.min(n, half + step); i++) {
          final dst = i * 3;
          _scrollBuf[dst] *= fade;
          _scrollBuf[dst + 1] *= fade;
          _scrollBuf[dst + 2] *= fade;
        }
      } else {
        for (var i = n - 1; i >= step; i--) {
          final dst = i * 3;
          final src = (i - step) * 3;
          _scrollBuf[dst] = _scrollBuf[src] * fade;
          _scrollBuf[dst + 1] = _scrollBuf[src + 1] * fade;
          _scrollBuf[dst + 2] = _scrollBuf[src + 2] * fade;
        }
        for (var i = 0; i < math.min(n, step); i++) {
          final dst = i * 3;
          _scrollBuf[dst] *= fade;
          _scrollBuf[dst + 1] *= fade;
          _scrollBuf[dst + 2] *= fade;
        }
      }
    } else {
      for (var i = 0; i < len; i++) {
        _scrollBuf[i] *= fade;
      }
    }

    // Frequency selects color position on the user's gradient (zero white-out!):
    // Bass -> start of gradient, Mids -> middle, Highs -> far end.
    final total = _smoothBass + _smoothMid + _smoothHigh + 1e-4;
    final freqPos =
        (_smoothMid * 0.45 + _smoothHigh * 0.95) / total;
    final gradPos = (freqPos * 0.8 + t * 0.12 * params.speed) % 1.0;

    // Punchy intensity: quiet moments stay dark, beats explode bright.
    final level = (_smoothEnergy * 0.55 + _smoothBass * 0.45 + _smoothBeat * 0.65)
        .clamp(0.0, 1.0);
    final intensity = level < 0.06 ? 0.0 : ((level - 0.06) / 0.94).clamp(0.0, 1.0);

    final injectColor = Float32List(3);
    gradient.sampleFloatInto(gradPos, intensity, injectColor, 0);

    if (params.mirror) {
      final center = n ~/ 2;
      final inject = math.max(1, shift.clamp(1, 2));
      for (var k = -inject; k <= inject; k++) {
        final idx = (center + k).clamp(0, n - 1) * 3;
        _scrollBuf[idx] = math.max(_scrollBuf[idx], injectColor[0]);
        _scrollBuf[idx + 1] = math.max(_scrollBuf[idx + 1], injectColor[1]);
        _scrollBuf[idx + 2] = math.max(_scrollBuf[idx + 2], injectColor[2]);
      }
    } else {
      final inject = math.max(1, shift.clamp(1, 2));
      for (var i = 0; i < math.min(n, inject); i++) {
        final idx = i * 3;
        _scrollBuf[idx] = math.max(_scrollBuf[idx], injectColor[0]);
        _scrollBuf[idx + 1] = math.max(_scrollBuf[idx + 1], injectColor[1]);
        _scrollBuf[idx + 2] = math.max(_scrollBuf[idx + 2], injectColor[2]);
      }
    }

    _work.setAll(0, _scrollBuf);
  }

  /// **Energy** (VU / Power meter): dramatic center-out bass bar using the
  /// active gradient (zero silence bleed, zero white-out) plus a glowing
  /// peak-hold comet dot and crisp beat flash along the bar.
  void _renderEnergy(
    int n,
    LedFxGradient gradient,
    EffectParams params,
    double t,
  ) {
    final len = n * 3;
    _work.fillRange(0, len, 0);

    final half = (n - 1) / 2.0;
    final span = params.mirror ? half : (n - 1).toDouble();
    final level = math.max(_smoothBass * 1.15, _smoothEnergy).clamp(0.0, 1.0);
    if (level < 0.05 && _peakHold < 0.06) return;

    final reach = ((level - 0.05) / 0.95).clamp(0.0, 1.0) * span;
    final peakPos = ((_peakHold - 0.05) / 0.95).clamp(0.0, 1.0) * span;
    final beatBoost = (0.85 + _smoothBeat * 0.25).clamp(0.85, 1.10);

    for (var i = 0; i < n; i++) {
      final dist = params.mirror ? (i - half).abs() : i.toDouble();
      final o = i * 3;
      if (dist <= reach && reach > 0.2) {
        final norm = span <= 0 ? 0.0 : dist / span;
        // Soft feather on the tip only when the bar is actually lit.
        final edge = ((reach - dist) / 1.5).clamp(0.0, 1.0);
        final brightness = (edge * beatBoost).clamp(0.0, 1.0);
        gradient.sampleFloatInto(
          norm * 0.85 + t * 0.08 * params.speed,
          brightness,
          _work,
          o,
        );
      }
      // Crisp glowing peak-hold dot.
      if (_peakHold > 0.08 && (dist - peakPos).abs() < 0.9) {
        final peakNorm = span <= 0 ? 0.0 : peakPos / span;
        final dot = Float32List(3);
        gradient.sampleFloatInto(peakNorm * 0.85 + 0.15, 1.0, dot, 0);
        _work[o] = math.min(255.0, math.max(_work[o], dot[0] * 1.15));
        _work[o + 1] = math.min(255.0, math.max(_work[o + 1], dot[1] * 1.15));
        _work[o + 2] = math.min(255.0, math.max(_work[o + 2], dot[2] * 1.15));
      }
    }
  }

  /// **Spectrum** (equalizer gradient): high-contrast bass → mid → high
  /// frequency mapping across the active gradient, with proper brightness and
  /// noise-floor cut so quiet passages drop cleanly dark.
  void _renderSpectrum(
    int n,
    LedFxGradient gradient,
    EffectParams params,
    double t,
  ) {
    final bCount = _smoothBands.length;
    if (bCount == 0) {
      _work.fillRange(0, n * 3, 0);
      return;
    }

    for (var i = 0; i < n; i++) {
      final norm = n <= 1 ? 0.0 : i / (n - 1);
      final fIdx = norm * math.max(0, bCount - 1);
      final lo = fIdx.floor().clamp(0, bCount - 1).toInt();
      final hi = (lo + 1).clamp(0, bCount - 1).toInt();
      final frac = fIdx - lo;
      final raw = _smoothBands[lo] * (1.0 - frac) + _smoothBands[hi] * frac;

      // Cut low room noise, boost musical contrast without double-gamma crush.
      final level = raw < 0.07 ? 0.0 : ((raw - 0.07) / 0.72).clamp(0.0, 1.0);
      final gradPos = (norm * 0.9 + t * 0.07 * params.speed) % 1.0;
      gradient.sampleFloatInto(gradPos, level, _work, i * 3);
    }
  }

  /// **Pulse**: whole-strip beat flash — the entire strip punches bright
  /// together on every kick and breathes smoothly down between beats (zero
  /// silence bleed, full gradient color).
  void _renderPulse(
    int n,
    LedFxGradient gradient,
    EffectParams params,
    double t,
  ) {
    final level = (_smoothBeat * 0.85 + _smoothBass * 0.35 + _smoothEnergy * 0.15)
        .clamp(0.0, 1.0);
    if (level < 0.06) {
      _work.fillRange(0, n * 3, 0);
      return;
    }
    final pulse = ((level - 0.06) / 0.94).clamp(0.0, 1.0);
    final center = (n - 1) / 2.0;
    for (var i = 0; i < n; i++) {
      final dist = center <= 0 ? 0.0 : (i - center).abs() / center;
      // Gentle center-weighted brightness lift so the whole strip flashes
      // as one cohesive wash instead of a traveling wave.
      final glow = (0.72 + (1.0 - dist) * 0.28) * pulse;
      gradient.sampleFloatInto(
        dist * 0.45 + t * 0.12 * params.speed,
        glow.clamp(0.0, 1.0),
        _work,
        i * 3,
      );
    }
  }

  /// Smoothly drifting **Gradient Fade** (pure ambient, zero audio reaction).
  void _renderFade(
    int n,
    LedFxGradient gradient,
    EffectParams params,
    double t,
  ) {
    for (var i = 0; i < n; i++) {
      final norm = n <= 1 ? 0.0 : i / (n - 1);
      gradient.sampleFloatInto(
        norm * 0.7 + t * 0.18 * params.speed,
        1.0,
        _work,
        i * 3,
      );
    }
  }

  void _applyMirror(int n) {
    final half = n ~/ 2;
    for (var i = 0; i < half; i++) {
      final src = i * 3;
      final dst = (n - 1 - i) * 3;
      _work[dst] = _work[src];
      _work[dst + 1] = _work[src + 1];
      _work[dst + 2] = _work[src + 2];
    }
  }

  /// Fast 3-tap weighted Gaussian-like blur scaled by strip density (`n`) so
  /// short WS2811 strips stay crisp while dense WS2812 strips look liquid-smooth.
  void _gaussianBlur1D(int n, double sigma) {
    if (n < 8) return;
    final lenScale = (n / 60.0).clamp(0.45, 2.2);
    final effSigma = sigma * lenScale;
    final passes = (effSigma > 1.8 && n >= 48) ? 2 : 1;
    final wCenter = (1.0 / (1.0 + effSigma * 0.75)).clamp(0.28, 0.9);
    final wSide = (1.0 - wCenter) * 0.5;

    for (var p = 0; p < passes; p++) {
      for (var i = 0; i < n; i++) {
        final prev = (i > 0 ? i - 1 : 0) * 3;
        final curr = i * 3;
        final next = (i < n - 1 ? i + 1 : n - 1) * 3;
        _temp[curr] =
            _work[prev] * wSide + _work[curr] * wCenter + _work[next] * wSide;
        _temp[curr + 1] = _work[prev + 1] * wSide +
            _work[curr + 1] * wCenter +
            _work[next + 1] * wSide;
        _temp[curr + 2] = _work[prev + 2] * wSide +
            _work[curr + 2] * wCenter +
            _work[next + 2] * wSide;
      }
      _work.setAll(0, _temp);
    }
  }
}
