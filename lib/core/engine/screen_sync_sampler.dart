import 'dart:math' as math;
import 'dart:typed_data';

/// Physical LED counts along each edge of the monitor (matches `wled-sync`).
class MonitorLayout {
  const MonitorLayout({
    this.right = 19,
    this.top = 36,
    this.left = 19,
    this.bottom = 30,
  });

  final int right;
  final int top;
  final int left;
  final int bottom;

  int get totalLeds => right + top + left + bottom;

  MonitorLayout copyWith({int? right, int? top, int? left, int? bottom}) =>
      MonitorLayout(
        right: (right ?? this.right).clamp(0, 500),
        top: (top ?? this.top).clamp(0, 500),
        left: (left ?? this.left).clamp(0, 500),
        bottom: (bottom ?? this.bottom).clamp(0, 500),
      );

  Map<String, dynamic> toJson() => {
        'right': right,
        'top': top,
        'left': left,
        'bottom': bottom,
      };

  factory MonitorLayout.fromJson(Map<String, dynamic> json) => MonitorLayout(
        right: (json['right'] as num?)?.toInt().clamp(0, 500) ?? 19,
        top: (json['top'] as num?)?.toInt().clamp(0, 500) ?? 36,
        left: (json['left'] as num?)?.toInt().clamp(0, 500) ?? 19,
        bottom: (json['bottom'] as num?)?.toInt().clamp(0, 500) ?? 30,
      );
}

/// Complete native Monitor Sync configuration (1:1 parity with `wled-sync`).
class ScreenSyncConfig {
  const ScreenSyncConfig({
    this.targetDeviceId,
    this.wledIp = '',
    this.ddpPort = 4048,
    this.rgbwDdp = false,
    this.fps = 25,
    this.smoothing = 0.7,
    this.decaySmoothing = 0.85,
    this.brightness = 1.0,
    this.blackThreshold = 14,
    this.saturationBoost = 1.45,
    this.gamma = 1.55,
    this.autoCropBlackBars = true,
    this.maxCropFraction = 0.30,
    this.sampleW = 64,
    this.sampleH = 36,
    this.borderDepth = 3,
    this.layout = const MonitorLayout(),
    this.bottomCoverage = 0.8,
    this.reverse = false,
    this.reverseTop = true,
    this.releaseOnExit = true,
    this.remoteHost = '',
  });

  final String? targetDeviceId;
  final String wledIp;
  final int ddpPort;
  final bool rgbwDdp;
  final int fps;
  final double smoothing;
  final double decaySmoothing;
  final double brightness;
  final int blackThreshold;
  final double saturationBoost;
  final double gamma;
  final bool autoCropBlackBars;
  final double maxCropFraction;
  final int sampleW;
  final int sampleH;
  final int borderDepth;
  final MonitorLayout layout;
  final double bottomCoverage;
  final bool reverse;
  final bool reverseTop;
  final bool releaseOnExit;

  /// Saved desktop PC IP used by Android remote toggle.
  final String remoteHost;

  ScreenSyncConfig copyWith({
    String? targetDeviceId,
    String? wledIp,
    int? ddpPort,
    bool? rgbwDdp,
    int? fps,
    double? smoothing,
    double? decaySmoothing,
    double? brightness,
    int? blackThreshold,
    double? saturationBoost,
    double? gamma,
    bool? autoCropBlackBars,
    double? maxCropFraction,
    int? sampleW,
    int? sampleH,
    int? borderDepth,
    MonitorLayout? layout,
    double? bottomCoverage,
    bool? reverse,
    bool? reverseTop,
    bool? releaseOnExit,
    String? remoteHost,
  }) =>
      ScreenSyncConfig(
        targetDeviceId: targetDeviceId ?? this.targetDeviceId,
        wledIp: wledIp ?? this.wledIp,
        ddpPort: ddpPort ?? this.ddpPort,
        rgbwDdp: rgbwDdp ?? this.rgbwDdp,
        fps: (fps ?? this.fps).clamp(5, 60),
        smoothing: (smoothing ?? this.smoothing).clamp(0.05, 1.0),
        decaySmoothing: (decaySmoothing ?? this.decaySmoothing).clamp(0.05, 1.0),
        brightness: (brightness ?? this.brightness).clamp(0.05, 1.0),
        blackThreshold: (blackThreshold ?? this.blackThreshold).clamp(0, 80),
        saturationBoost:
            (saturationBoost ?? this.saturationBoost).clamp(0.5, 2.5),
        gamma: (gamma ?? this.gamma).clamp(0.8, 3.0),
        autoCropBlackBars: autoCropBlackBars ?? this.autoCropBlackBars,
        maxCropFraction:
            (maxCropFraction ?? this.maxCropFraction).clamp(0.0, 0.45),
        sampleW: sampleW ?? this.sampleW,
        sampleH: sampleH ?? this.sampleH,
        borderDepth: (borderDepth ?? this.borderDepth).clamp(1, 10),
        layout: layout ?? this.layout,
        bottomCoverage: (bottomCoverage ?? this.bottomCoverage).clamp(0.1, 1.0),
        reverse: reverse ?? this.reverse,
        reverseTop: reverseTop ?? this.reverseTop,
        releaseOnExit: releaseOnExit ?? this.releaseOnExit,
        remoteHost: remoteHost ?? this.remoteHost,
      );

  Map<String, dynamic> toJson() => {
        'targetDeviceId': targetDeviceId,
        'wled_ip': wledIp,
        'ddp_port': ddpPort,
        'rgbw_ddp': rgbwDdp,
        'fps': fps,
        'smoothing': smoothing,
        'decay_smoothing': decaySmoothing,
        'brightness': brightness,
        'black_threshold': blackThreshold,
        'saturation_boost': saturationBoost,
        'gamma': gamma,
        'auto_crop_black_bars': autoCropBlackBars,
        'max_crop_fraction': maxCropFraction,
        'sample_w': sampleW,
        'sample_h': sampleH,
        'border_depth': borderDepth,
        'layout': layout.toJson(),
        'bottom_coverage': bottomCoverage,
        'reverse': reverse,
        'reverse_top': reverseTop,
        'release_on_exit': releaseOnExit,
        'remote_host': remoteHost,
      };

  factory ScreenSyncConfig.fromJson(Map<String, dynamic> json) =>
      ScreenSyncConfig(
        targetDeviceId: json['targetDeviceId'] as String?,
        wledIp: json['wled_ip'] as String? ?? '',
        ddpPort: (json['ddp_port'] as num?)?.toInt() ?? 4048,
        rgbwDdp: json['rgbw_ddp'] as bool? ?? false,
        fps: (json['fps'] as num?)?.toInt().clamp(5, 60) ?? 25,
        smoothing: (json['smoothing'] as num?)?.toDouble() ?? 0.7,
        decaySmoothing: (json['decay_smoothing'] as num?)?.toDouble() ?? 0.85,
        brightness: (json['brightness'] as num?)?.toDouble() ?? 1.0,
        blackThreshold: (json['black_threshold'] as num?)?.toInt() ?? 14,
        saturationBoost: (json['saturation_boost'] as num?)?.toDouble() ?? 1.45,
        gamma: (json['gamma'] as num?)?.toDouble() ?? 1.55,
        autoCropBlackBars: json['auto_crop_black_bars'] as bool? ?? true,
        maxCropFraction: (json['max_crop_fraction'] as num?)?.toDouble() ?? 0.30,
        sampleW: (json['sample_w'] as num?)?.toInt() ?? 64,
        sampleH: (json['sample_h'] as num?)?.toInt() ?? 36,
        borderDepth: (json['border_depth'] as num?)?.toInt() ?? 3,
        layout: json['layout'] is Map<String, dynamic>
            ? MonitorLayout.fromJson(json['layout'] as Map<String, dynamic>)
            : const MonitorLayout(),
        bottomCoverage: (json['bottom_coverage'] as num?)?.toDouble() ?? 0.8,
        reverse: json['reverse'] as bool? ?? false,
        reverseTop: json['reverse_top'] as bool? ?? true,
        releaseOnExit: json['release_on_exit'] as bool? ?? true,
        remoteHost: json['remote_host'] as String? ?? '',
      );
}

/// Pure-Dart stateful monitor edge sampler — 1:1 port of `wled-sync/sync.py`.
class ScreenSyncSampler {
  ScreenSyncSampler();

  List<double>? _cropState;
  Float32List? _smoothed;

  void reset() {
    _cropState = null;
    _smoothed = null;
  }

  /// Processes a raw packed RGB8 video frame (`w * h * 3` bytes) and returns
  /// smoothed LED RGB8 bytes (`totalLeds * 3`).
  Uint8List processFrame(Uint8List rgbFrame, int w, int h, ScreenSyncConfig cfg) {
    final total = cfg.layout.totalLeds;
    if (total <= 0 || rgbFrame.length < w * h * 3) {
      return Uint8List(0);
    }

    final raw = _sampleEdges(rgbFrame, w, h, cfg);
    final needed = total * 3;
    if (_smoothed == null || _smoothed!.length != needed) {
      _smoothed = Float32List.fromList(raw);
    } else {
      final attack = cfg.smoothing.clamp(0.05, 1.0);
      final decay = cfg.decaySmoothing.clamp(0.05, 1.0);
      for (var i = 0; i < total; i++) {
        final o = i * 3;
        final sr = _smoothed![o];
        final sg = _smoothed![o + 1];
        final sb = _smoothed![o + 2];
        final r = raw[o];
        final g = raw[o + 1];
        final b = raw[o + 2];

        final ar = r < sr ? decay : attack;
        final ag = g < sg ? decay : attack;
        final ab = b < sb ? decay : attack;
        var nr = sr + ar * (r - sr);
        var ng = sg + ag * (g - sg);
        var nb = sb + ab * (b - sb);

        if (math.max(nr, math.max(ng, nb)) < 2.0 &&
            math.max(r, math.max(g, b)) == 0.0) {
          nr = ng = nb = 0.0;
        }
        _smoothed![o] = nr;
        _smoothed![o + 1] = ng;
        _smoothed![o + 2] = nb;
      }
    }

    final out = Uint8List(needed);
    for (var i = 0; i < needed; i++) {
      out[i] = _smoothed![i].round().clamp(0, 255);
    }
    return out;
  }

  /// Converts RGB8 bytes to 4-channel RGBW payload matching `sync.py`'s
  /// balanced-white extraction.
  static Uint8List packRgbw(Uint8List rgbBytes) {
    final pixels = rgbBytes.length ~/ 3;
    final out = Uint8List(pixels * 4);
    for (var i = 0; i < pixels; i++) {
      final r = rgbBytes[i * 3];
      final g = rgbBytes[i * 3 + 1];
      final b = rgbBytes[i * 3 + 2];
      final minC = math.min(r, math.min(g, b));
      final maxC = math.max(r, math.max(g, b));
      final o = i * 4;
      if (maxC > 0 && (minC / maxC) > 0.80) {
        out[o] = r - minC;
        out[o + 1] = g - minC;
        out[o + 2] = b - minC;
        out[o + 3] = minC;
      } else {
        out[o] = r;
        out[o + 1] = g;
        out[o + 2] = b;
        out[o + 3] = 0;
      }
    }
    return out;
  }

  static List<int> detectActiveBounds(
    Uint8List buf,
    int w,
    int h,
    double thresh,
    double maxFrac,
  ) {
    final maxYCrop = (h * maxFrac).floor();
    final maxXCrop = (w * maxFrac).floor();

    (double, int) rowLumaStats(int y) {
      final xStart = math.max(0, (w * 0.1).floor());
      final xEnd = math.min(w, (w * 0.9).floor());
      var hits = 0;
      var total = 0;
      final count = math.max(1, xEnd - xStart);
      for (var x = xStart; x < xEnd; x++) {
        final idx = (y * w + x) * 3;
        final m = math.max(buf[idx], math.max(buf[idx + 1], buf[idx + 2]));
        total += m;
        if (m > thresh) hits++;
      }
      return (total / count, hits);
    }

    bool colActive(int x) {
      final yStart = math.max(0, (h * 0.1).floor());
      final yEnd = math.min(h, (h * 0.9).floor());
      var hits = 0;
      for (var y = yStart; y < yEnd; y++) {
        final idx = (y * w + x) * 3;
        final m = math.max(buf[idx], math.max(buf[idx + 1], buf[idx + 2]));
        if (m > thresh) hits++;
      }
      return hits >= math.max(2, (yEnd - yStart) ~/ 10);
    }

    final minRowHits = math.max(2, (w * 0.8).floor() ~/ 10);
    var y0 = 0;
    while (y0 < maxYCrop) {
      final (avgM, hits) = rowLumaStats(y0);
      if (y0 == 0 && avgM > 160 && h > 1) {
        final (nextAvg, _) = rowLumaStats(1);
        if (nextAvg < thresh * 2) break;
      }
      if (hits >= minRowHits) break;
      y0++;
    }

    var y1 = h;
    while ((h - y1) < maxYCrop && (y1 - 1) > y0) {
      final (_, hits) = rowLumaStats(y1 - 1);
      if (hits >= minRowHits) break;
      y1--;
    }

    var x0 = 0;
    while (x0 < maxXCrop && !colActive(x0)) {
      x0++;
    }

    var x1 = w;
    while ((w - x1) < maxXCrop && (x1 - 1) > x0 && !colActive(x1 - 1)) {
      x1--;
    }

    return [x0, y0, x1, y1];
  }

  List<int> _smoothBounds(List<int> bounds, {double alpha = 0.25}) {
    if (_cropState == null) {
      _cropState = bounds.map((v) => v.toDouble()).toList();
    } else {
      for (var i = 0; i < 4; i++) {
        _cropState![i] = _cropState![i] + alpha * (bounds[i] - _cropState![i]);
      }
    }
    return _cropState!.map((v) => v.round()).toList();
  }

  List<double> _sampleEdges(
    Uint8List buf,
    int w,
    int h,
    ScreenSyncConfig cfg,
  ) {
    final depth = math.max(1, cfg.borderDepth);
    final thresh = cfg.blackThreshold.toDouble();
    final layout = cfg.layout;

    final bounds = cfg.autoCropBlackBars
        ? _smoothBounds(
            detectActiveBounds(buf, w, h, thresh, cfg.maxCropFraction),
          )
        : [0, 0, w, h];

    final bx0 = bounds[0].clamp(0, w - 1);
    final by0 = bounds[1].clamp(0, h - 1);
    final bx1 = bounds[2].clamp(bx0 + 1, w);
    final by1 = bounds[3].clamp(by0 + 1, h);
    final aw = math.max(1, bx1 - bx0);
    final ah = math.max(1, by1 - by0);

    List<double> avgRect(int x0, int y0, int x1, int y1) {
      var r = 0.0, g = 0.0, b = 0.0;
      var count = 0;
      for (var y = y0; y < y1; y++) {
        for (var x = x0; x < x1; x++) {
          final idx = (y * w + x) * 3;
          r += buf[idx];
          g += buf[idx + 1];
          b += buf[idx + 2];
          count++;
        }
      }
      if (count == 0) return [0.0, 0.0, 0.0];
      final inv = 1.0 / count;
      return [r * inv, g * inv, b * inv];
    }

    final leds = <List<double>>[];

    // 1. Right: bottom -> top
    if (layout.right > 0) {
      final rx0 = math.max(bx0, bx1 - depth);
      for (var i = 0; i < layout.right; i++) {
        final y1 = by1 - (i * ah ~/ layout.right);
        final y0 = math.max(
          by0,
          math.min(y1 - 1, by1 - ((i + 1) * ah ~/ layout.right)),
        );
        leds.add(avgRect(rx0, y0, bx1, y1));
      }
    }

    // 2. Top: right -> left when reverseTop is true
    if (layout.top > 0) {
      final ty1 = math.min(by1, by0 + depth);
      final topLeds = <List<double>>[];
      for (var i = 0; i < layout.top; i++) {
        final x0 = bx0 + (i * aw ~/ layout.top);
        final x1 = math.max(x0 + 1, bx0 + ((i + 1) * aw ~/ layout.top));
        topLeds.add(avgRect(x0, by0, math.min(bx1, x1), ty1));
      }
      if (cfg.reverseTop) {
        leds.addAll(topLeds.reversed);
      } else {
        leds.addAll(topLeds);
      }
    }

    // 3. Left: top -> bottom
    if (layout.left > 0) {
      final lx1 = math.min(bx1, bx0 + depth);
      for (var i = 0; i < layout.left; i++) {
        final y0 = by0 + (i * ah ~/ layout.left);
        final y1 = math.max(y0 + 1, by0 + ((i + 1) * ah ~/ layout.left));
        leds.add(avgRect(bx0, y0, lx1, math.min(by1, y1)));
      }
    }

    // 4. Bottom: left -> right (trimmed to bottomCoverage)
    if (layout.bottom > 0) {
      final byStart = math.max(by0, by1 - depth);
      final cov = cfg.bottomCoverage.clamp(0.1, 1.0);
      final effW = math.max(1, (aw * cov).round());
      for (var i = 0; i < layout.bottom; i++) {
        final x0 = bx0 + (i * effW ~/ layout.bottom);
        final x1 = math.max(x0 + 1, bx0 + ((i + 1) * effW ~/ layout.bottom));
        leds.add(avgRect(x0, byStart, math.min(bx1, x1), by1));
      }
    }

    if (cfg.reverse) {
      final rev = leds.reversed.toList();
      leds
        ..clear()
        ..addAll(rev);
    }

    final result = List<double>.filled(leds.length * 3, 0.0);
    for (var i = 0; i < leds.length; i++) {
      var r = leds[i][0];
      var g = leds[i][1];
      var b = leds[i][2];
      final o = i * 3;
      if (math.max(r, math.max(g, b)) <= thresh) {
        result[o] = 0;
        result[o + 1] = 0;
        result[o + 2] = 0;
        continue;
      }
      if (cfg.saturationBoost != 1.0) {
        final boosted = boostHsvSaturation(r, g, b, cfg.saturationBoost);
        r = boosted.$1;
        g = boosted.$2;
        b = boosted.$3;
      }
      if (cfg.gamma != 1.0) {
        r = math.pow((r / 255.0).clamp(0.0, 1.0), cfg.gamma).toDouble() * 255.0;
        g = math.pow((g / 255.0).clamp(0.0, 1.0), cfg.gamma).toDouble() * 255.0;
        b = math.pow((b / 255.0).clamp(0.0, 1.0), cfg.gamma).toDouble() * 255.0;
      }
      result[o] = (r * cfg.brightness).clamp(0.0, 255.0);
      result[o + 1] = (g * cfg.brightness).clamp(0.0, 255.0);
      result[o + 2] = (b * cfg.brightness).clamp(0.0, 255.0);
    }
    return result;
  }

  /// Exact HSV saturation boost matching Python's `colorsys.rgb_to_hsv`.
  static (double, double, double) boostHsvSaturation(
    double r,
    double g,
    double b,
    double satBoost,
  ) {
    final rn = r / 255.0;
    final gn = g / 255.0;
    final bn = b / 255.0;
    final maxC = math.max(rn, math.max(gn, bn));
    final minC = math.min(rn, math.min(gn, bn));
    final delta = maxC - minC;

    if (delta == 0.0 || maxC == 0.0) return (r, g, b);

    double h;
    if (maxC == rn) {
      h = ((gn - bn) / delta) % 6.0;
    } else if (maxC == gn) {
      h = ((bn - rn) / delta) + 2.0;
    } else {
      h = ((rn - gn) / delta) + 4.0;
    }
    if (h < 0) h += 6.0;

    final s = (delta / maxC * satBoost).clamp(0.0, 1.0);
    final v = maxC;

    final c = v * s;
    final x = c * (1.0 - ((h % 2.0) - 1.0).abs());
    final m = v - c;

    double ro, go, bo;
    if (h < 1) {
      ro = c; go = x; bo = 0;
    } else if (h < 2) {
      ro = x; go = c; bo = 0;
    } else if (h < 3) {
      ro = 0; go = c; bo = x;
    } else if (h < 4) {
      ro = 0; go = x; bo = c;
    } else if (h < 5) {
      ro = x; go = 0; bo = c;
    } else {
      ro = c; go = 0; bo = x;
    }

    return ((ro + m) * 255.0, (go + m) * 255.0, (bo + m) * 255.0);
  }
}
