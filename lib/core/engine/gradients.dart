import 'dart:typed_data';

import '../models/color.dart';

/// Multi-stop perceptual gradient with a precomputed 256-entry RGB8 lookup table
/// for zero-allocation sampling inside the DSP Isolate at 60+ FPS.
class LumisGradient {
  LumisGradient({
    required this.id,
    required this.name,
    required this.stops,
  }) : assert(stops.length >= 2) {
    _lut = _buildLut(stops);
  }

  final String id;
  final String name;
  final List<RgbColor> stops;
  late final Uint8List _lut;

  /// Samples the gradient at normalized position `t` (wraps modulo 1.0).
  RgbColor sample(double t) {
    var x = t % 1.0;
    if (x < 0) x += 1.0;
    final idx = (x * 255).round().clamp(0, 255) * 3;
    return RgbColor(_lut[idx], _lut[idx + 1], _lut[idx + 2]);
  }

  /// Writes RGB bytes directly into [out] at byte offset [outOffset].
  void sampleInto(double t, double scale, Uint8List out, int outOffset) {
    var x = t % 1.0;
    if (x < 0) x += 1.0;
    final idx = (x * 255).round().clamp(0, 255) * 3;
    final s = scale.clamp(0.0, 1.0);
    out[outOffset] = (_lut[idx] * s).round().clamp(0, 255);
    out[outOffset + 1] = (_lut[idx + 1] * s).round().clamp(0, 255);
    out[outOffset + 2] = (_lut[idx + 2] * s).round().clamp(0, 255);
  }

  /// Writes RGB float values (0..255) directly into [out] at float offset [o].
  void sampleFloatInto(double t, double scale, Float32List out, int o) {
    var x = t % 1.0;
    if (x < 0) x += 1.0;
    final idx = (x * 255).round().clamp(0, 255) * 3;
    final s = scale.clamp(0.0, 1.0);
    out[o] = _lut[idx] * s;
    out[o + 1] = _lut[idx + 1] * s;
    out[o + 2] = _lut[idx + 2] * s;
  }

  static Uint8List _buildLut(List<RgbColor> stops) {
    final lut = Uint8List(256 * 3);
    final segments = stops.length - 1;
    for (var i = 0; i < 256; i++) {
      final pos = (i / 255.0) * segments;
      final seg = pos.floor().clamp(0, segments - 1);
      final frac = pos - seg;
      final c = RgbColor.lerp(stops[seg], stops[seg + 1], frac);
      final o = i * 3;
      lut[o] = c.r;
      lut[o + 1] = c.g;
      lut[o + 2] = c.b;
    }
    return lut;
  }
}

/// Multi-stop perceptual gradient catalog for Lumis effects.
class LumisGradients {
  LumisGradients._();

  static final List<LumisGradient> all = [
    LumisGradient(
      id: 'blade',
      name: 'Blade',
      stops: const [
        RgbColor(255, 0, 128),
        RgbColor(120, 0, 255),
        RgbColor(0, 180, 255),
        RgbColor(0, 255, 190),
      ],
    ),
    LumisGradient(
      id: 'rainbow',
      name: 'Rainbow',
      stops: const [
        RgbColor(255, 0, 0),
        RgbColor(255, 160, 0),
        RgbColor(255, 255, 0),
        RgbColor(0, 255, 80),
        RgbColor(0, 180, 255),
        RgbColor(160, 0, 255),
        RgbColor(255, 0, 120),
      ],
    ),
    LumisGradient(
      id: 'rust',
      name: 'Fire / Rust',
      stops: const [
        RgbColor(180, 10, 0),
        RgbColor(255, 65, 0),
        RgbColor(255, 165, 0),
        RgbColor(255, 240, 120),
      ],
    ),
    LumisGradient(
      id: 'dancefloor',
      name: 'Dancefloor',
      stops: const [
        RgbColor(255, 0, 80),
        RgbColor(255, 120, 0),
        RgbColor(0, 240, 255),
        RgbColor(120, 0, 255),
      ],
    ),
    LumisGradient(
      id: 'plasma',
      name: 'Plasma',
      stops: const [
        RgbColor(13, 8, 135),
        RgbColor(126, 3, 168),
        RgbColor(204, 71, 120),
        RgbColor(248, 149, 64),
        RgbColor(240, 249, 33),
      ],
    ),
    LumisGradient(
      id: 'sunset',
      name: 'Sunset',
      stops: const [
        RgbColor(255, 94, 58),
        RgbColor(255, 42, 104),
        RgbColor(142, 45, 226),
        RgbColor(255, 195, 113),
      ],
    ),
    LumisGradient(
      id: 'ocean',
      name: 'Ocean',
      stops: const [
        RgbColor(0, 24, 96),
        RgbColor(0, 110, 220),
        RgbColor(0, 225, 255),
        RgbColor(80, 255, 200),
      ],
    ),
    LumisGradient(
      id: 'jungle',
      name: 'Jungle',
      stops: const [
        RgbColor(0, 80, 20),
        RgbColor(0, 200, 70),
        RgbColor(160, 255, 40),
        RgbColor(0, 220, 180),
      ],
    ),
    LumisGradient(
      id: 'viridis',
      name: 'Viridis',
      stops: const [
        RgbColor(68, 1, 84),
        RgbColor(59, 82, 139),
        RgbColor(33, 145, 140),
        RgbColor(94, 201, 98),
        RgbColor(253, 231, 37),
      ],
    ),
  ];

  static final Map<String, LumisGradient> _customCache = {};

  /// Prefix used to encode user-defined gradients directly in `gradientId`
  /// (e.g. `custom:ff0080,00f0ff,ffe600`), so they work seamlessly across the
  /// DSP isolate, JSON backup, and automatic LAN config sync.
  static const String customPrefix = 'custom:';

  static bool isCustomId(String id) => id.startsWith(customPrefix);

  static String encodeCustomId(List<RgbColor> stops) {
    final hexes = stops.map(
      (c) =>
          '${c.r.toRadixString(16).padLeft(2, '0')}'
          '${c.g.toRadixString(16).padLeft(2, '0')}'
          '${c.b.toRadixString(16).padLeft(2, '0')}',
    );
    return '$customPrefix${hexes.join(',')}';
  }

  static List<RgbColor> decodeCustomStops(String id) {
    if (!isCustomId(id)) return const [];
    final raw = id.substring(customPrefix.length).split(',');
    final out = <RgbColor>[];
    for (final part in raw) {
      final clean = part.trim();
      if (clean.length != 6) continue;
      final val = int.tryParse(clean, radix: 16);
      if (val == null) continue;
      out.add(RgbColor((val >> 16) & 0xFF, (val >> 8) & 0xFF, val & 0xFF));
    }
    return out;
  }

  static LumisGradient byId(String id) {
    if (isCustomId(id)) {
      final cached = _customCache[id];
      if (cached != null) return cached;
      final stops = decodeCustomStops(id);
      if (stops.length >= 2) {
        if (_customCache.length > 16) _customCache.clear();
        final built = LumisGradient(
          id: id,
          name: 'Custom',
          stops: stops,
        );
        _customCache[id] = built;
        return built;
      }
    }
    for (final g in all) {
      if (g.id == id) return g;
    }
    return all.first;
  }
}
