import 'dart:math' as math;
import 'dart:typed_data';

import '../models/color.dart';
import '../models/scene.dart';
import 'audio_frame.dart';
import 'gradients.dart';

/// Tuning parameters shared across all LedFx-style effects.
class EffectParams {
  const EffectParams({
    this.gradientId = 'blade',
    this.mirror = true,
    this.blur = 1.6,
    this.decay = 0.88,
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

/// Stateful per-strip LedFx-grade DSP renderer.
///
/// Each strip (or preview bar) gets its own [EffectRenderer] instance so
/// temporal smoothing, scrolling trails, bass/mid/high exp-filters, sparks,
/// and spatial Gaussian blur run smoothly with zero cross-strip corruption.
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
  double _scrollAccum = 0;
  double _sparkFlash = 0;
  final math.Random _rng = math.Random(42);

  // Precomputed 256-entry Gamma LUT (gamma = 1.25) — eliminates per-pixel pow().
  static final Float32List _gammaLut = () {
    final lut = Float32List(256);
    for (var i = 0; i < 256; i++) {
      lut[i] = math.pow(i / 255.0, 1.25).toDouble() * 255.0;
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

    // 1. Update smoothed mel bands & Bass / Mid / High energies.
    final bandCount = audio.bands.length;
    if (_smoothBands.length != bandCount && bandCount > 0) {
      _smoothBands = Float32List(bandCount);
    }
    final decayAlpha = (1.0 - params.decay.clamp(0.0, 0.96)).clamp(0.04, 0.65);
    const attackAlpha = 0.88;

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

    _smoothBass = _expFilter(_smoothBass, rawBass, 0.90, decayAlpha);
    _smoothMid = _expFilter(_smoothMid, rawMid, 0.86, decayAlpha);
    _smoothHigh = _expFilter(_smoothHigh, rawHigh, 0.92, decayAlpha * 1.15);
    _smoothEnergy = _expFilter(_smoothEnergy, audio.energy, 0.88, decayAlpha);
    _smoothBeat = _expFilter(
      _smoothBeat,
      audio.beat,
      0.95,
      (decayAlpha * 0.85).clamp(0.04, 0.45),
    );

    if (audio.beat > 0.55) {
      _sparkFlash = math.min(1.0, _sparkFlash + audio.beat * 0.8);
    } else {
      _sparkFlash *= params.decay.clamp(0.5, 0.94);
    }

    final gradient = LedFxGradients.byId(params.gradientId);
    final master = (brightness.clamp(0, 255) / 255.0);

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
        _renderScroll(pixelCount, params);
        break;

      case EffectMode.energy:
        _renderEnergy(pixelCount, params);
        break;

      case EffectMode.wavelength:
        _renderWavelength(pixelCount, gradient, params, elapsedSeconds);
        break;

      case EffectMode.power:
        _renderPower(pixelCount, gradient, params, elapsedSeconds);
        break;

      case EffectMode.bars:
        _renderBars(pixelCount, gradient, params, elapsedSeconds);
        break;

      case EffectMode.beatPulse:
        _renderBeatPulse(pixelCount, gradient, params, elapsedSeconds);
        break;

      case EffectMode.fade:
        _renderFade(pixelCount, gradient, params, elapsedSeconds);
        break;
    }

    // 3. Apply LedFx signature Gaussian spatial blur (1–2 fast separable passes).
    if (mode != EffectMode.off && params.blur > 0.1 && pixelCount >= 3) {
      _gaussianBlur1D(pixelCount, params.blur.clamp(0.0, 3.0));
    }

    // 4. Mirror symmetry if requested (for effects that render full length).
    if (params.mirror &&
        (mode == EffectMode.wavelength ||
            mode == EffectMode.bars ||
            mode == EffectMode.fade)) {
      _applyMirror(pixelCount);
    }

    // 5. Quantize float buffer with master brightness & precomputed Gamma LUT.
    for (var i = 0; i < len; i++) {
      final idx = _work[i].round().clamp(0, 255);
      out[i] = (_gammaLut[idx] * master).round().clamp(0, 255);
    }

    return out;
  }

  /// Classic LedFx **Scroll**: injects Bass(R) / Mid(G) / High(B) at the origin
  /// and scrolls smoothly outward with gentle decay.
  void _renderScroll(int n, EffectParams params) {
    final len = n * 3;
    final fade = (0.90 + params.decay * 0.095).clamp(0.84, 0.99);
    // Normalize scroll step to strip length (60 px reference) so WS2811 grouped
    // strips and high-density WS2812 strips travel at the same visual speed.
    final lenScale = (n / 60.0).clamp(0.35, 3.0);
    _scrollAccum += (0.45 + _smoothEnergy * 1.45) * params.speed * lenScale;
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
      } else {
        for (var i = n - 1; i >= step; i--) {
          final dst = i * 3;
          final src = (i - step) * 3;
          _scrollBuf[dst] = _scrollBuf[src] * fade;
          _scrollBuf[dst + 1] = _scrollBuf[src + 1] * fade;
          _scrollBuf[dst + 2] = _scrollBuf[src + 2] * fade;
        }
      }
    } else {
      for (var i = 0; i < len; i++) {
        _scrollBuf[i] *= fade;
      }
    }

    // Punchy Bass -> Red/Orange, Mid -> Green/Cyan, High -> Blue/Magenta
    final r = (_smoothBass * 255.0 * 1.25).clamp(0.0, 255.0);
    final g = (_smoothMid * 255.0 * 1.15).clamp(0.0, 255.0);
    final b = (_smoothHigh * 255.0 * 1.35).clamp(0.0, 255.0);

    if (params.mirror) {
      final center = n ~/ 2;
      final inject = math.max(1, shift.clamp(1, 3));
      for (var k = -inject; k <= inject; k++) {
        final idx = (center + k).clamp(0, n - 1) * 3;
        _scrollBuf[idx] = math.max(_scrollBuf[idx], r);
        _scrollBuf[idx + 1] = math.max(_scrollBuf[idx + 1], g);
        _scrollBuf[idx + 2] = math.max(_scrollBuf[idx + 2], b);
      }
    } else {
      final inject = math.max(1, shift.clamp(1, 3));
      for (var i = 0; i < math.min(n, inject); i++) {
        final idx = i * 3;
        _scrollBuf[idx] = r;
        _scrollBuf[idx + 1] = g;
        _scrollBuf[idx + 2] = b;
      }
    }

    _work.setAll(0, _scrollBuf);
  }

  /// Classic LedFx **Energy**: overlapping RGB bass/mid/high bars expanding
  /// smoothly from center (or left) and blended by Gaussian blur.
  void _renderEnergy(int n, EffectParams params) {
    final len = n * 3;
    _work.fillRange(0, len, 0);

    final half = n / 2.0;
    final bassLen = _smoothBass.clamp(0.0, 1.0) * (params.mirror ? half : n);
    final midLen = _smoothMid.clamp(0.0, 1.0) * (params.mirror ? half : n);
    final highLen = _smoothHigh.clamp(0.0, 1.0) * (params.mirror ? half : n);

    for (var i = 0; i < n; i++) {
      final dist = params.mirror ? (i + 0.5 - half).abs() : i.toDouble();
      final o = i * 3;
      final r = (1.0 - (dist - bassLen).clamp(0.0, 2.0) / 2.0);
      final g = (1.0 - (dist - midLen).clamp(0.0, 2.0) / 2.0);
      final b = (1.0 - (dist - highLen).clamp(0.0, 2.0) / 2.0);
      _work[o] = (dist <= bassLen ? 255.0 : 255.0 * r);
      _work[o + 1] = (dist <= midLen ? 255.0 : 255.0 * g);
      _work[o + 2] = (dist <= highLen ? 255.0 : 255.0 * b);
    }
  }

  /// Classic LedFx **Wavelength**: mel-spectrum intensity directly modulates
  /// a drifting perceptual multi-stop gradient.
  void _renderWavelength(
    int n,
    LedFxGradient gradient,
    EffectParams params,
    double t,
  ) {
    final bCount = _smoothBands.length;
    for (var i = 0; i < n; i++) {
      final norm = n <= 1 ? 0.0 : i / (n - 1);
      final fIdx = norm * math.max(0, bCount - 1);
      final lo = fIdx.floor().clamp(0, math.max(0, bCount - 1)).toInt();
      final hi = (lo + 1).clamp(0, math.max(0, bCount - 1)).toInt();
      final frac = fIdx - lo;
      final level = bCount == 0
          ? 0.0
          : (_smoothBands[lo] * (1.0 - frac) + _smoothBands[hi] * frac);

      final gradPos = norm + t * 0.08 * params.speed;
      gradient.sampleFloatInto(
        gradPos,
        math.pow(level.clamp(0.0, 1.0), 1.15).toDouble(),
        _work,
        i * 3,
      );
    }
  }

  /// Classic LedFx **Power**: energetic gradient bar expanding with bass/energy
  /// plus bright white transient sparks on beats.
  void _renderPower(
    int n,
    LedFxGradient gradient,
    EffectParams params,
    double t,
  ) {
    final len = n * 3;
    _work.fillRange(0, len, 0);
    final half = n / 2.0;
    final power = math.max(_smoothEnergy, _smoothBass * 1.1).clamp(0.0, 1.0);
    final reach = power * (params.mirror ? half : n);

    for (var i = 0; i < n; i++) {
      final dist = params.mirror ? (i + 0.5 - half).abs() : i.toDouble();
      final o = i * 3;
      if (dist <= reach) {
        final norm = (params.mirror ? half : n) <= 0
            ? 0.0
            : dist / (params.mirror ? half : n);
        gradient.sampleFloatInto(
          norm * 0.8 + t * 0.1 * params.speed,
          0.95,
          _work,
          o,
        );
      }
    }

    // Add hot white beat sparks scaled gently with strip pixel count so short
    // WS2811 grouped strips don't flash oversized blocks.
    if (_sparkFlash > 0.25 && n > 6) {
      final sparkCount =
          ((n / 60.0) * (1 + (_sparkFlash * 3))).round().clamp(1, 8);
      final sparkScale = n < 30 ? 0.65 : 1.0;
      for (var s = 0; s < sparkCount; s++) {
        final pos = _rng.nextInt(n);
        final o = pos * 3;
        final intensity = _sparkFlash * 255.0 * sparkScale;
        _work[o] = math.min(255.0, _work[o] + intensity);
        _work[o + 1] = math.min(255.0, _work[o + 1] + intensity);
        _work[o + 2] = math.min(255.0, _work[o + 2] + intensity);
      }
    }
  }

  /// Classic LedFx **Bars**: crisp segmented equalizer blocks colored by the
  /// active gradient. Adapts band count automatically for short WS2811 strips.
  void _renderBars(
    int n,
    LedFxGradient gradient,
    EffectParams params,
    double t,
  ) {
    final fullBands = math.max(1, _smoothBands.length);
    final visibleBands = n < 32 ? math.max(1, math.min(fullBands, n ~/ 2)) : fullBands;
    final useGapMask = n >= 32;
    for (var i = 0; i < n; i++) {
      final norm = n <= 1 ? 0.0 : i / (n - 1);
      final visBand = (norm * visibleBands).floor().clamp(0, visibleBands - 1);
      final srcBand =
          ((visBand * fullBands) ~/ visibleBands).clamp(0, fullBands - 1);
      final level = _smoothBands.isEmpty ? 0.0 : _smoothBands[srcBand];
      final localPos = (norm * visibleBands) - visBand;
      final gapMask =
          (!useGapMask || (localPos > 0.12 && localPos < 0.88)) ? 1.0 : 0.15;
      gradient.sampleFloatInto(
        norm + t * 0.06 * params.speed,
        level * gapMask,
        _work,
        i * 3,
      );
    }
  }

  /// Crisp **Beat Pulse**: radial beat flash with silky exponential decay.
  void _renderBeatPulse(
    int n,
    LedFxGradient gradient,
    EffectParams params,
    double t,
  ) {
    final pulse = (0.12 + _smoothBeat * 0.88).clamp(0.0, 1.0);
    final center = (n - 1) / 2.0;
    for (var i = 0; i < n; i++) {
      final dist = center <= 0 ? 0.0 : (i - center).abs() / center;
      final wave = (1.0 - dist * (0.75 - _smoothEnergy * 0.55)).clamp(0.0, 1.0);
      gradient.sampleFloatInto(
        dist * 0.6 + t * 0.12 * params.speed,
        pulse * wave,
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
