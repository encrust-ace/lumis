import 'dart:math' as math;
import 'dart:typed_data';

import '../models/device.dart';

/// Placement preset for any light participating in Monitor Sync.
enum SyncZoneRole {
  perimeter(
    'Monitor Perimeter',
    '4-edge strip behind the monitor',
    1.0,
    SyncResponseFeel.snappy,
  ),
  leftStand(
    'Left Stand',
    'Vertical bar or bulb on the left edge',
    0.85,
    SyncResponseFeel.balanced,
  ),
  rightStand(
    'Right Stand',
    'Vertical bar or bulb on the right edge',
    0.85,
    SyncResponseFeel.balanced,
  ),
  leftWing(
    'Left Desk / Wall',
    'Horizontal strip away from left side (soft glow)',
    0.65,
    SyncResponseFeel.soft,
  ),
  rightWing(
    'Right Desk / Wall',
    'Horizontal strip away from right side (soft glow)',
    0.65,
    SyncResponseFeel.soft,
  ),
  ambient(
    'Room Ambient',
    'Whole-screen average wash (ceiling / lamp)',
    0.55,
    SyncResponseFeel.soft,
  );

  const SyncZoneRole(
    this.label,
    this.description,
    this.defaultBrightness,
    this.defaultFeel,
  );

  final String label;
  final String description;
  final double defaultBrightness;
  final SyncResponseFeel defaultFeel;

  static SyncZoneRole fromName(String? raw) => SyncZoneRole.values.firstWhere(
        (r) => r.name == raw,
        orElse: () => SyncZoneRole.ambient,
      );
}

/// How fast a synced zone reacts to screen color changes.
enum SyncResponseFeel {
  snappy('Snappy', 0.72, 0.85),
  balanced('Balanced', 0.45, 0.62),
  soft('Soft', 0.22, 0.35);

  const SyncResponseFeel(this.label, this.attackAlpha, this.decayAlpha);

  final String label;
  final double attackAlpha;
  final double decayAlpha;

  static SyncResponseFeel fromName(String? raw) =>
      SyncResponseFeel.values.firstWhere(
        (f) => f.name == raw,
        orElse: () => SyncResponseFeel.balanced,
      );
}

/// A single WLED or WiZ light assigned to a Monitor Sync zone.
class SyncZoneTarget {
  const SyncZoneTarget({
    required this.deviceId,
    required this.name,
    required this.protocol,
    required this.host,
    this.port = 4048,
    this.e131Universe = 1,
    this.ledCount = 1,
    this.role = SyncZoneRole.perimeter,
    this.brightnessScale = 1.0,
    this.feel = SyncResponseFeel.snappy,
    this.reverse = false,
    this.enabled = true,
  });

  final String deviceId;
  final String name;
  final LightProtocol protocol;
  final String host;
  final int port;
  final int e131Universe;
  final int ledCount;
  final SyncZoneRole role;
  final double brightnessScale;
  final SyncResponseFeel feel;
  final bool reverse;
  final bool enabled;

  SyncZoneTarget copyWith({
    String? name,
    String? host,
    int? port,
    int? e131Universe,
    int? ledCount,
    SyncZoneRole? role,
    double? brightnessScale,
    SyncResponseFeel? feel,
    bool? reverse,
    bool? enabled,
  }) =>
      SyncZoneTarget(
        deviceId: deviceId,
        name: name ?? this.name,
        protocol: protocol,
        host: host ?? this.host,
        port: port ?? this.port,
        e131Universe: (e131Universe ?? this.e131Universe).clamp(1, 63999),
        ledCount: (ledCount ?? this.ledCount).clamp(1, 2000),
        role: role ?? this.role,
        brightnessScale:
            (brightnessScale ?? this.brightnessScale).clamp(0.1, 1.0),
        feel: feel ?? this.feel,
        reverse: reverse ?? this.reverse,
        enabled: enabled ?? this.enabled,
      );

  Map<String, dynamic> toJson() => {
        'deviceId': deviceId,
        'name': name,
        'protocol': protocol.name,
        'host': host,
        'port': port,
        if (port == 5568) 'e131Universe': e131Universe,
        'ledCount': ledCount,
        'role': role.name,
        'brightnessScale': brightnessScale,
        'feel': feel.name,
        'reverse': reverse,
        'enabled': enabled,
      };

  factory SyncZoneTarget.fromJson(Map<String, dynamic> json) => SyncZoneTarget(
        deviceId: json['deviceId'] as String? ?? 'unknown',
        name: json['name'] as String? ?? 'Light',
        protocol: LightProtocol.fromName(json['protocol'] as String? ?? 'wled'),
        host: json['host'] as String? ?? '',
        port: (json['port'] as num?)?.toInt() ?? 4048,
        e131Universe:
            ((json['e131Universe'] as num?)?.toInt() ?? 1).clamp(1, 63999),
        ledCount: (json['ledCount'] as num?)?.toInt().clamp(1, 2000) ?? 1,
        role: SyncZoneRole.fromName(json['role'] as String?),
        brightnessScale: (json['brightnessScale'] as num?)?.toDouble() ?? 1.0,
        feel: SyncResponseFeel.fromName(json['feel'] as String?),
        reverse: json['reverse'] as bool? ?? false,
        enabled: json['enabled'] as bool? ?? true,
      );
}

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

/// Global Ambilight/Hue-style intensity preset controlling brightness,
/// response speed, saturation, and anti-flicker damping across all zones.
enum SyncIntensity {
  subtle(
    label: 'Subtle',
    brightness: 0.65,
    smoothing: 0.28,
    decaySmoothing: 0.40,
    saturationBoost: 1.20,
    antiFlicker: true,
    deadband: 4.0,
  ),
  moderate(
    label: 'Moderate',
    brightness: 0.85,
    smoothing: 0.50,
    decaySmoothing: 0.65,
    saturationBoost: 1.35,
    antiFlicker: true,
    deadband: 3.0,
  ),
  high(
    label: 'High',
    brightness: 1.0,
    smoothing: 0.70,
    decaySmoothing: 0.85,
    saturationBoost: 1.45,
    antiFlicker: true,
    deadband: 2.5,
  ),
  intense(
    label: 'Intense',
    brightness: 1.0,
    smoothing: 0.92,
    decaySmoothing: 0.95,
    saturationBoost: 1.75,
    antiFlicker: false,
    deadband: 1.0,
  );

  const SyncIntensity({
    required this.label,
    required this.brightness,
    required this.smoothing,
    required this.decaySmoothing,
    required this.saturationBoost,
    required this.antiFlicker,
    required this.deadband,
  });

  final String label;
  final double brightness;
  final double smoothing;
  final double decaySmoothing;
  final double saturationBoost;
  final bool antiFlicker;
  final double deadband;

  static SyncIntensity fromName(String? raw) =>
      SyncIntensity.values.firstWhere(
        (i) => i.name == raw,
        orElse: () => SyncIntensity.high,
      );
}

/// Complete native Monitor Sync configuration (1:1 parity with `wled-sync` +
/// multi-device Sync Zones).
class ScreenSyncConfig {
  const ScreenSyncConfig({
    this.targetDeviceId,
    this.wledIp = '',
    this.ddpPort = 4048,
    this.rgbwDdp = false,
    this.fps = 30,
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
    this.bottomCoverage = 1.0,
    this.reverse = false,
    this.reverseTop = true,
    this.releaseOnExit = true,
    this.antiFlicker = true,
    this.deadband = 2.5,
    this.minBacklight = 0.0,
    this.intensity = SyncIntensity.high,
    this.remoteHost = '',
    this.targets = const [],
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

  /// HyperHDR-style anti-flicker hysteresis and softer scene-cut/burst snaps.
  final bool antiFlicker;

  /// Per-channel ΔRGB deadband below which static/dark shimmer is ignored.
  final double deadband;

  /// Optional minimum ambient bias-light floor (0.0 = pure off on black).
  final double minBacklight;

  /// Active Ambilight/Hue-style global intensity preset.
  final SyncIntensity intensity;

  /// Saved desktop PC IP used by Android remote toggle.
  final String remoteHost;

  /// Multi-device Sync Zone targets (monitor perimeter, stands, wings, ambient).
  final List<SyncZoneTarget> targets;

  /// Applies a global [SyncIntensity] preset to the tuned parameters.
  ScreenSyncConfig withIntensity(SyncIntensity preset) => copyWith(
        intensity: preset,
        brightness: preset.brightness,
        smoothing: preset.smoothing,
        decaySmoothing: preset.decaySmoothing,
        saturationBoost: preset.saturationBoost,
        antiFlicker: preset.antiFlicker,
        deadband: preset.deadband,
      );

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
    bool? antiFlicker,
    double? deadband,
    double? minBacklight,
    SyncIntensity? intensity,
    String? remoteHost,
    List<SyncZoneTarget>? targets,
  }) =>
      ScreenSyncConfig(
        targetDeviceId: targetDeviceId ?? this.targetDeviceId,
        wledIp: wledIp ?? this.wledIp,
        ddpPort: ddpPort ?? this.ddpPort,
        rgbwDdp: rgbwDdp ?? this.rgbwDdp,
        fps: (fps ?? this.fps).clamp(5, 30),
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
        antiFlicker: antiFlicker ?? this.antiFlicker,
        deadband: (deadband ?? this.deadband).clamp(0.0, 12.0),
        minBacklight: (minBacklight ?? this.minBacklight).clamp(0.0, 0.25),
        intensity: intensity ?? this.intensity,
        remoteHost: remoteHost ?? this.remoteHost,
        targets: targets ?? this.targets,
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
        'anti_flicker': antiFlicker,
        'deadband': deadband,
        'min_backlight': minBacklight,
        'intensity': intensity.name,
        'remote_host': remoteHost,
        'targets': targets.map((t) => t.toJson()).toList(),
      };

  factory ScreenSyncConfig.fromJson(Map<String, dynamic> json) {
    final wledIp = json['wled_ip'] as String? ?? '';
    final ddpPort = (json['ddp_port'] as num?)?.toInt() ?? 4048;
    final layout = json['layout'] is Map<String, dynamic>
        ? MonitorLayout.fromJson(json['layout'] as Map<String, dynamic>)
        : const MonitorLayout();

    var targets = <SyncZoneTarget>[];
    if (json['targets'] is List) {
      targets = (json['targets'] as List)
          .whereType<Map<String, dynamic>>()
          .map(SyncZoneTarget.fromJson)
          .toList();
    } else if (wledIp.isNotEmpty) {
      // Backwards-compatible migration from single-strip config.
      targets = [
        SyncZoneTarget(
          deviceId: (json['targetDeviceId'] as String?) ?? 'wled_monitor',
          name: 'Monitor Backlight',
          protocol: LightProtocol.wled,
          host: wledIp,
          port: ddpPort,
          ledCount: layout.totalLeds,
          role: SyncZoneRole.perimeter,
          brightnessScale: 1.0,
          feel: SyncResponseFeel.snappy,
        ),
      ];
    }

    return ScreenSyncConfig(
      targetDeviceId: json['targetDeviceId'] as String?,
      wledIp: wledIp,
      ddpPort: ddpPort,
      rgbwDdp: json['rgbw_ddp'] as bool? ?? false,
      fps: (json['fps'] as num?)?.toInt().clamp(5, 30) ?? 30,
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
      layout: layout,
      bottomCoverage: (json['bottom_coverage'] as num?)?.toDouble() ?? 1.0,
      reverse: json['reverse'] as bool? ?? false,
      reverseTop: json['reverse_top'] as bool? ?? true,
      releaseOnExit: json['release_on_exit'] as bool? ?? true,
      antiFlicker: json['anti_flicker'] as bool? ?? true,
      deadband: (json['deadband'] as num?)?.toDouble().clamp(0.0, 12.0) ?? 2.5,
      minBacklight:
          (json['min_backlight'] as num?)?.toDouble().clamp(0.0, 0.25) ?? 0.0,
      intensity: SyncIntensity.fromName(json['intensity'] as String?),
      remoteHost: json['remote_host'] as String? ?? '',
      targets: targets,
    );
  }
}

/// Pure-Dart stateful monitor & multi-zone sampler.
class ScreenSyncSampler {
  ScreenSyncSampler();

  static const double _refFrameSeconds = 0.04; // 25 FPS reference timing
  static const int _cropShrinkConfirmFrames = 6;

  List<double>? _cropState;
  List<int>? _pendingBounds;
  int _pendingBoundsCount = 0;
  Float32List? _smoothed;
  Float32List? _gammaLut;
  double _lutGamma = -1.0;
  double _zoneBaseline = 35.0;
  double _burstWave = 0.0;
  double _burstIntensity = 0.0;

  void reset() {
    _cropState = null;
    _pendingBounds = null;
    _pendingBoundsCount = 0;
    _smoothed = null;
    _zoneBaseline = 35.0;
    _burstWave = 0.0;
    _burstIntensity = 0.0;
  }

  /// Returns a precomputed 256-entry Gamma LUT (0..255 -> 0..255).
  Float32List _ensureGammaLut(double gamma) {
    if (_gammaLut != null && (_lutGamma - gamma).abs() < 1e-4) {
      return _gammaLut!;
    }
    final lut = Float32List(256);
    for (var i = 0; i < 256; i++) {
      lut[i] = math.pow(i / 255.0, gamma).toDouble() * 255.0;
    }
    _gammaLut = lut;
    _lutGamma = gamma;
    return lut;
  }

  double _applyGamma(double value, double gamma) {
    if (gamma == 1.0) return value;
    final lut = _ensureGammaLut(gamma);
    final idx = value.round().clamp(0, 255);
    return lut[idx];
  }

  /// Converts a 25-FPS reference alpha into a frame-rate-independent alpha
  /// using elapsed frame delta [dtSeconds].
  static double timeAdjustedAlpha(double refAlpha, double dtSeconds) {
    final a = refAlpha.clamp(0.01, 0.999);
    final dt = dtSeconds.clamp(0.005, 0.25);
    return (1.0 - math.pow(1.0 - a, dt / _refFrameSeconds).toDouble())
        .clamp(0.01, 0.999);
  }

  /// Processes a frame for the classic 4-edge monitor perimeter strip.
  Uint8List processFrame(
    Uint8List rgbFrame,
    int w,
    int h,
    ScreenSyncConfig cfg, {
    double? dtSeconds,
  }) {
    final total = cfg.layout.totalLeds;
    if (total <= 0 || rgbFrame.length < w * h * 3) {
      return Uint8List(0);
    }
    final dt = dtSeconds ?? (1.0 / math.max(1, cfg.fps));
    final raw = _samplePerimeter(rgbFrame, w, h, cfg);
    return _smoothAndQuantize(
      raw,
      total,
      timeAdjustedAlpha(cfg.smoothing.clamp(0.05, 1.0), dt),
      timeAdjustedAlpha(cfg.decaySmoothing.clamp(0.05, 1.0), dt),
      antiFlicker: cfg.antiFlicker,
      deadband: cfg.deadband,
      minBacklightRgb: cfg.minBacklight * 255.0 * cfg.brightness,
    );
  }

  /// Processes a frame for any [SyncZoneTarget] using its placement preset,
  /// brightness scale, response feel, and direction reversal.
  Uint8List processZone(
    Uint8List rgbFrame,
    int w,
    int h,
    ScreenSyncConfig cfg,
    SyncZoneTarget target, {
    double? dtSeconds,
  }) {
    if (rgbFrame.length < w * h * 3) return Uint8List(0);
    final dt = dtSeconds ?? (1.0 / math.max(1, cfg.fps));
    final refBaseAttack = cfg.smoothing.clamp(0.05, 1.0);
    final refBaseDecay = cfg.decaySmoothing.clamp(0.05, 1.0);

    if (target.role == SyncZoneRole.perimeter) {
      final raw = _samplePerimeter(rgbFrame, w, h, cfg);
      final total = cfg.layout.totalLeds;
      final scaled = List<double>.generate(
        raw.length,
        (i) => raw[i] * target.brightnessScale,
      );
      return _smoothAndQuantize(
        scaled,
        total,
        timeAdjustedAlpha(refBaseAttack, dt),
        timeAdjustedAlpha(refBaseDecay, dt),
        antiFlicker: cfg.antiFlicker,
        deadband: cfg.deadband,
        minBacklightRgb:
            cfg.minBacklight * 255.0 * cfg.brightness * target.brightnessScale,
      );
    }

    final ledCount = math.max(1, target.ledCount);
    final raw = _sampleZoneRegion(rgbFrame, w, h, cfg, target, ledCount);
    // Bypass soft attack during a detected burst so explosions snap cleanly.
    // Anti-flicker caps the jump slightly to avoid harsh strobing.
    final burstCap = cfg.antiFlicker ? 0.78 : 0.92;
    final refAttack =
        _burstIntensity > 0.30 ? math.max(refBaseAttack, burstCap) : refBaseAttack;
    return _smoothAndQuantize(
      raw,
      ledCount,
      timeAdjustedAlpha(refAttack, dt),
      timeAdjustedAlpha(refBaseDecay, dt),
      antiFlicker: cfg.antiFlicker,
      deadband: cfg.deadband,
      minBacklightRgb:
          cfg.minBacklight * 255.0 * cfg.brightness * target.brightnessScale,
    );
  }

  Uint8List _smoothAndQuantize(
    List<double> raw,
    int totalLeds,
    double attack,
    double decay, {
    required bool antiFlicker,
    required double deadband,
    required double minBacklightRgb,
  }) {
    final needed = totalLeds * 3;
    if (_smoothed == null || _smoothed!.length != needed) {
      _smoothed = Float32List.fromList(raw);
    } else {
      // Hard scene-cut detection: if the average RGB delta across the zone is
      // huge, snap immediately on true cuts instead of smearing old colors.
      var diffSum = 0.0;
      for (var i = 0; i < needed; i++) {
        diffSum += (raw[i] - _smoothed![i]).abs();
      }
      final avgDiff = diffSum / needed;
      final hardCutThreshold = antiFlicker ? 115.0 : 72.0;
      if (avgDiff > hardCutThreshold) {
        _smoothed = Float32List.fromList(raw);
      } else {
        final effAttack =
            (antiFlicker && avgDiff > 72.0) ? math.max(attack, 0.65) : attack;
        for (var i = 0; i < totalLeds; i++) {
          final o = i * 3;
          final sr = _smoothed![o];
          final sg = _smoothed![o + 1];
          final sb = _smoothed![o + 2];
          final r = raw[o];
          final g = raw[o + 1];
          final b = raw[o + 2];

          final isBlackTarget = math.max(r, math.max(g, b)) == 0.0;

          final dr = r - sr;
          final dg = g - sg;
          final db = b - sb;

          final ar = r < sr ? decay : effAttack;
          final ag = g < sg ? decay : effAttack;
          final ab = b < sb ? decay : effAttack;

          var nr = (antiFlicker && !isBlackTarget && dr.abs() < deadband)
              ? sr
              : sr + ar * dr;
          var ng = (antiFlicker && !isBlackTarget && dg.abs() < deadband)
              ? sg
              : sg + ag * dg;
          var nb = (antiFlicker && !isBlackTarget && db.abs() < deadband)
              ? sb
              : sb + ab * db;

          if (math.max(nr, math.max(ng, nb)) < 2.0 && isBlackTarget) {
            nr = ng = nb = 0.0;
          }
          _smoothed![o] = nr;
          _smoothed![o + 1] = ng;
          _smoothed![o + 2] = nb;
        }
      }
    }

    final floor = minBacklightRgb.clamp(0.0, 64.0);
    final out = Uint8List(needed);
    for (var i = 0; i < needed; i++) {
      final v = _smoothed![i] < floor ? floor : _smoothed![i];
      out[i] = v.round().clamp(0, 255);
    }
    return out;
  }

  List<double> _sampleZoneRegion(
    Uint8List buf,
    int w,
    int h,
    ScreenSyncConfig cfg,
    SyncZoneTarget target,
    int ledCount,
  ) {
    final thresh = cfg.blackThreshold.toDouble();
    final bounds = cfg.autoCropBlackBars
        ? _smoothBounds(
            detectActiveBounds(buf, w, h, thresh, cfg.maxCropFraction),
          )
        : [0, 0, w, h];

    final bx0 = bounds[0].clamp(0, w - 1).toInt();
    final by0 = bounds[1].clamp(0, h - 1).toInt();
    final bx1 = bounds[2].clamp(bx0 + 1, w).toInt();
    final by1 = bounds[3].clamp(by0 + 1, h).toInt();
    final aw = math.max(1, bx1 - bx0);
    final ah = math.max(1, by1 - by0);

    List<double> avgRect(int x0, int y0, int x1, int y1) {
      final sx0 = x0.clamp(bx0, bx1 - 1);
      final sy0 = y0.clamp(by0, by1 - 1);
      final sx1 = math.max(sx0 + 1, x1.clamp(bx0 + 1, bx1));
      final sy1 = math.max(sy0 + 1, y1.clamp(by0 + 1, by1));
      // Saturation + luminance weighted average keeps vivid accents pure
      // (e.g. orange fireball on dark sky stays orange instead of muddy brown).
      var r = 0.0, g = 0.0, b = 0.0, wSum = 0.0;
      for (var y = sy0; y < sy1; y++) {
        for (var x = sx0; x < sx1; x++) {
          final idx = (y * w + x) * 3;
          final pr = buf[idx];
          final pg = buf[idx + 1];
          final pb = buf[idx + 2];
          final maxC = math.max(pr, math.max(pg, pb));
          final minC = math.min(pr, math.min(pg, pb));
          final chroma = maxC - minC;
          final weight = 1.0 + (chroma / 255.0) * 3.0 + (maxC / 255.0) * 1.2;
          r += pr * weight;
          g += pg * weight;
          b += pb * weight;
          wSum += weight;
        }
      }
      if (wSum == 0.0) return [0.0, 0.0, 0.0];
      final inv = 1.0 / wSum;
      return [r * inv, g * inv, b * inv];
    }

    final leds = <List<double>>[];
    switch (target.role) {
      case SyncZoneRole.leftStand:
        final rx1 = (bx0 + math.max<int>(1, (aw * 0.18).round())).toInt();
        for (var i = 0; i < ledCount; i++) {
          // Bottom -> top by default
          final int y1 = by1 - (i * ah ~/ ledCount);
          final int y0 = math.max<int>(
            by0,
            math.min<int>(y1 - 1, by1 - ((i + 1) * ah ~/ ledCount)),
          );
          leds.add(avgRect(bx0, y0, rx1, y1));
        }
        break;

      case SyncZoneRole.rightStand:
        final rx0 = (bx1 - math.max<int>(1, (aw * 0.18).round())).toInt();
        for (var i = 0; i < ledCount; i++) {
          final int y1 = by1 - (i * ah ~/ ledCount);
          final int y0 = math.max<int>(
            by0,
            math.min<int>(y1 - 1, by1 - ((i + 1) * ah ~/ ledCount)),
          );
          leds.add(avgRect(rx0, y0, bx1, y1));
        }
        break;

      case SyncZoneRole.leftWing:
        // Sample left 32% of screen, center 45% height (avoids taskbar/header
        // washing out the whole strip). Map with gentle falloff away from the monitor.
        final xMax = (bx0 + math.max<int>(1, (aw * 0.32).round())).toInt();
        final yMin = by0 + (ah * 0.27).round();
        final yMax = by1 - (ah * 0.28).round();
        final segW = math.max<int>(1, xMax - bx0);
        for (var i = 0; i < ledCount; i++) {
          final int x0 = bx0 + (i * segW ~/ ledCount);
          final int x1 = math.max<int>(x0 + 1, bx0 + ((i + 1) * segW ~/ ledCount));
          leds.add(avgRect(x0, yMin, x1, yMax));
        }
        break;

      case SyncZoneRole.rightWing:
        final xMin = (bx1 - math.max<int>(1, (aw * 0.32).round())).toInt();
        final yMin = by0 + (ah * 0.27).round();
        final yMax = by1 - (ah * 0.28).round();
        final segW = math.max<int>(1, bx1 - xMin);
        for (var i = 0; i < ledCount; i++) {
          final int x0 = xMin + (i * segW ~/ ledCount);
          final int x1 = math.max<int>(x0 + 1, xMin + ((i + 1) * segW ~/ ledCount));
          leds.add(avgRect(x0, yMin, x1, yMax));
        }
        break;

      case SyncZoneRole.ambient:
        final avg = avgRect(bx0, by0, bx1, by1);
        for (var i = 0; i < ledCount; i++) {
          leds.add(avg);
        }
        break;

      case SyncZoneRole.perimeter:
        break;
    }

    if (target.reverse) {
      final rev = leds.reversed.toList();
      leds
        ..clear()
        ..addAll(rev);
    }

    final isWing =
        target.role == SyncZoneRole.leftWing ||
        target.role == SyncZoneRole.rightWing;
    final isStand =
        target.role == SyncZoneRole.leftStand ||
        target.role == SyncZoneRole.rightStand;

    // 1. Dynamic scene baseline + transient burst detector (length-independent).
    //    Calm scenes stay subtle and moody; sudden flashes/explosions go BOOM!
    double framePeak = 0.0;
    for (final c in leds) {
      final p = math.max(c[0], math.max(c[1], c[2]));
      if (p > framePeak) framePeak = p;
    }
    final jump = (framePeak - _zoneBaseline) / 255.0;
    if (jump > 0.14) {
      // Sudden flash/explosion on this side of the screen!
      _burstIntensity = math.min(1.0, math.max(_burstIntensity, jump * 2.2));
      _burstWave = 0.0; // Launch shockwave from monitor edge outward
    } else {
      _burstIntensity *= 0.86;
    }
    // Advance shockwave across normalized 0..1 strip length (works for 10 or 300 LEDs).
    _burstWave = math.min(1.6, _burstWave + 0.16);
    // Slow baseline follower adapts to bright daytime scenes vs dark night scenes.
    _zoneBaseline = _zoneBaseline + (framePeak - _zoneBaseline) * 0.08;

    // Wings use a higher dark floor and deeper gamma so calm/dark scenes stay dark,
    // while bursts temporarily open brightness and distance all the way down the wall.
    final effThresh = isWing ? thresh * 1.65 : thresh;
    final effGamma = isWing ? (cfg.gamma + 0.35).clamp(1.2, 3.0) : cfg.gamma;
    final baseBri = cfg.brightness * target.brightnessScale;
    final result = List<double>.filled(leds.length * 3, 0.0);

    for (var i = 0; i < leds.length; i++) {
      var r = leds[i][0];
      var g = leds[i][1];
      var b = leds[i][2];
      final o = i * 3;
      final peak = math.max(r, math.max(g, b));
      if (peak <= effThresh && _burstIntensity < 0.08) {
        result[o] = 0;
        result[o + 1] = 0;
        result[o + 2] = 0;
        continue;
      }

      var scale = baseBri;
      if (isWing && leds.length > 1) {
        final t = i / (leds.length - 1);
        final dist = target.role == SyncZoneRole.leftWing
            ? (target.reverse ? t : (1.0 - t))
            : (target.reverse ? (1.0 - t) : t);

        // Ambient reach follows local energy; bursts punch all the way to 1.0.
        final energyNorm =
            ((peak - effThresh) / (255.0 - effThresh)).clamp(0.0, 1.0);
        final reach = (0.28 + energyNorm * 0.62 + _burstIntensity * 0.65)
            .clamp(0.28, 1.35);
        var falloff = (1.0 - dist / reach).clamp(0.0, 1.0);
        falloff = math.pow(falloff, 1.25).toDouble();

        // Shockwave crest travelling outward along the wall on a burst.
        double waveBoost = 0.0;
        if (_burstIntensity > 0.05) {
          final waveDist = (dist - _burstWave).abs();
          if (waveDist < 0.28) {
            waveBoost = (1.0 - waveDist / 0.28) * _burstIntensity * 0.9;
          }
        }
        scale = (baseBri * falloff + waveBoost).clamp(0.0, 1.35);
      } else if (isStand) {
        // Industry-standard vertical stand feel (Hue Play / Corsair LT100):
        // slightly punchier on explosions so peripheral flashes pop.
        scale = (baseBri * (1.0 + _burstIntensity * 0.35)).clamp(0.0, 1.25);
      }

      if (cfg.saturationBoost != 1.0) {
        final boosted = boostHsvSaturation(r, g, b, cfg.saturationBoost);
        r = boosted.$1;
        g = boosted.$2;
        b = boosted.$3;
      }
      if (effGamma != 1.0) {
        r = _applyGamma(r, effGamma);
        g = _applyGamma(g, effGamma);
        b = _applyGamma(b, effGamma);
      }
      result[o] = (r * scale).clamp(0.0, 255.0);
      result[o + 1] = (g * scale).clamp(0.0, 255.0);
      result[o + 2] = (b * scale).clamp(0.0, 255.0);
    }

    // Density-aware spatial smoothing for stands and wings:
    // skip on very short strips (< 8 px), 1 pass on medium strips,
    // and 2 passes on dense WS2812 strips (>= 96 px).
    if ((isStand || isWing) && leds.length >= 8) {
      final passes = leds.length >= 96 ? 2 : 1;
      for (var p = 0; p < passes; p++) {
        final copy = List<double>.from(result);
        for (var i = 0; i < leds.length; i++) {
          final prev = (i > 0 ? i - 1 : 0) * 3;
          final curr = i * 3;
          final next = (i < leds.length - 1 ? i + 1 : leds.length - 1) * 3;
          result[curr] = copy[prev] * 0.25 + copy[curr] * 0.5 + copy[next] * 0.25;
          result[curr + 1] =
              copy[prev + 1] * 0.25 + copy[curr + 1] * 0.5 + copy[next + 1] * 0.25;
          result[curr + 2] =
              copy[prev + 2] * 0.25 + copy[curr + 2] * 0.5 + copy[next + 2] * 0.25;
        }
      }
    }
    return result;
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
      _pendingBounds = List<int>.from(bounds);
      _pendingBoundsCount = 0;
      return bounds;
    }

    // HyperHDR-style black-bar consistency counter:
    // - Expanding outward (bright content enters a cropped bar) reacts immediately.
    // - Shrinking inward (new black bar) requires N agreeing frames to prevent wobble.
    final current = _cropState!.map((v) => v.round()).toList();
    final isExpanding = bounds[0] < current[0] ||
        bounds[1] < current[1] ||
        bounds[2] > current[2] ||
        bounds[3] > current[3];

    if (isExpanding) {
      _pendingBounds = null;
      _pendingBoundsCount = 0;
      for (var i = 0; i < 4; i++) {
        _cropState![i] = _cropState![i] + math.max(alpha, 0.5) * (bounds[i] - _cropState![i]);
      }
      return _cropState!.map((v) => v.round()).toList();
    }

    final sameAsCurrent = (bounds[0] - current[0]).abs() <= 1 &&
        (bounds[1] - current[1]).abs() <= 1 &&
        (bounds[2] - current[2]).abs() <= 1 &&
        (bounds[3] - current[3]).abs() <= 1;

    if (sameAsCurrent) {
      _pendingBounds = null;
      _pendingBoundsCount = 0;
      return current;
    }

    final matchesPending = _pendingBounds != null &&
        (bounds[0] - _pendingBounds![0]).abs() <= 1 &&
        (bounds[1] - _pendingBounds![1]).abs() <= 1 &&
        (bounds[2] - _pendingBounds![2]).abs() <= 1 &&
        (bounds[3] - _pendingBounds![3]).abs() <= 1;

    if (matchesPending) {
      _pendingBoundsCount++;
    } else {
      _pendingBounds = List<int>.from(bounds);
      _pendingBoundsCount = 1;
    }

    if (_pendingBoundsCount >= _cropShrinkConfirmFrames) {
      for (var i = 0; i < 4; i++) {
        _cropState![i] = _cropState![i] + alpha * (bounds[i] - _cropState![i]);
      }
    }
    return _cropState!.map((v) => v.round()).toList();
  }

  List<double> _samplePerimeter(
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

    final bx0 = bounds[0].clamp(0, w - 1).toInt();
    final by0 = bounds[1].clamp(0, h - 1).toInt();
    final bx1 = bounds[2].clamp(bx0 + 1, w).toInt();
    final by1 = bounds[3].clamp(by0 + 1, h).toInt();
    final aw = math.max(1, bx1 - bx0);
    final ah = math.max(1, by1 - by0);

    List<double> avgRect(int x0, int y0, int x1, int y1) {
      // Saturation + luminance weighted average for crisp, non-muddy perimeter colors.
      var r = 0.0, g = 0.0, b = 0.0, wSum = 0.0;
      for (var y = y0; y < y1; y++) {
        for (var x = x0; x < x1; x++) {
          final idx = (y * w + x) * 3;
          final pr = buf[idx];
          final pg = buf[idx + 1];
          final pb = buf[idx + 2];
          final maxC = math.max(pr, math.max(pg, pb));
          final minC = math.min(pr, math.min(pg, pb));
          final chroma = maxC - minC;
          final weight = 1.0 + (chroma / 255.0) * 3.0 + (maxC / 255.0) * 1.2;
          r += pr * weight;
          g += pg * weight;
          b += pb * weight;
          wSum += weight;
        }
      }
      if (wSum == 0.0) return [0.0, 0.0, 0.0];
      final inv = 1.0 / wSum;
      return [r * inv, g * inv, b * inv];
    }

    final leds = <List<double>>[];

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

    if (layout.left > 0) {
      final lx1 = math.min(bx1, bx0 + depth);
      for (var i = 0; i < layout.left; i++) {
        final y0 = by0 + (i * ah ~/ layout.left);
        final y1 = math.max(y0 + 1, by0 + ((i + 1) * ah ~/ layout.left));
        leds.add(avgRect(bx0, y0, lx1, math.min(by1, y1)));
      }
    }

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
        r = _applyGamma(r, cfg.gamma);
        g = _applyGamma(g, cfg.gamma);
        b = _applyGamma(b, cfg.gamma);
      }
      result[o] = (r * cfg.brightness).clamp(0.0, 255.0);
      result[o + 1] = (g * cfg.brightness).clamp(0.0, 255.0);
      result[o + 2] = (b * cfg.brightness).clamp(0.0, 255.0);
    }
    return result;
  }

  static int max(int a, int b) => a > b ? a : b;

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
