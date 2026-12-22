/// Pure-Dart color and CCT types shared by UI, drivers, and DSP Isolate.
class RgbColor {
  const RgbColor(this.r, this.g, this.b)
      : assert(r >= 0 && r <= 255),
        assert(g >= 0 && g <= 255),
        assert(b >= 0 && b <= 255);

  final int r;
  final int g;
  final int b;

  static const RgbColor black = RgbColor(0, 0, 0);
  static const RgbColor white = RgbColor(255, 255, 255);
  static const RgbColor warmWhite = RgbColor(255, 198, 138);
  static const RgbColor coolWhite = RgbColor(214, 232, 255);

  /// 24-bit packed 0xRRGGBB representation.
  int toInt() => (r << 16) | (g << 8) | b;

  /// Converts 0xRRGGBB (or 0xAARRGGBB ignoring alpha) to [RgbColor].
  factory RgbColor.fromInt(int value) => RgbColor(
        (value >> 16) & 0xFF,
        (value >> 8) & 0xFF,
        value & 0xFF,
      );

  RgbColor scaled(double factor) {
    final f = factor.clamp(0.0, 1.0);
    return RgbColor(
      (r * f).round().clamp(0, 255),
      (g * f).round().clamp(0, 255),
      (b * f).round().clamp(0, 255),
    );
  }

  static RgbColor lerp(RgbColor a, RgbColor b, double t) {
    final clamped = t.clamp(0.0, 1.0);
    return RgbColor(
      (a.r + (b.r - a.r) * clamped).round().clamp(0, 255),
      (a.g + (b.g - a.g) * clamped).round().clamp(0, 255),
      (a.b + (b.b - a.b) * clamped).round().clamp(0, 255),
    );
  }

  List<int> toList() => [r, g, b];

  factory RgbColor.fromJson(List<dynamic> json) => RgbColor(
        (json[0] as num).toInt().clamp(0, 255),
        (json[1] as num).toInt().clamp(0, 255),
        (json[2] as num).toInt().clamp(0, 255),
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RgbColor && r == other.r && g == other.g && b == other.b;

  @override
  int get hashCode => Object.hash(r, g, b);

  @override
  String toString() => 'RgbColor($r, $g, $b)';
}
