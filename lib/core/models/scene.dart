import 'color.dart';

/// Real-time audio-reactive effects rendered in the DSP Isolate.
enum EffectMode {
  scroll(
    'Scroll',
    'Gradient waves shooting outward on every beat',
    true,
  ),
  energy(
    'Energy',
    'Center-out bass meter with peak-hold & beat flash',
    true,
  ),
  wavelength(
    'Spectrum',
    'High-contrast bass → mid → high equalizer gradient',
    true,
  ),
  beatPulse(
    'Pulse',
    'Whole-strip beat flash with silky exponential decay',
    true,
  ),
  fade('Gradient Fade', 'Smooth flowing multi-stop gradient (no audio)', false),
  solid('Single Color', 'Steady solid color wash', false),
  off('Off', 'Blackout all streaming targets', false);

  const EffectMode(this.label, this.description, this.isAudioReactive);
  final String label;
  final String description;
  final bool isAudioReactive;

  /// Parses an [EffectMode] name from JSON, migrating removed legacy modes
  /// (`power` → `energy`, `bars` → `wavelength`) transparently.
  static EffectMode fromName(String? name, {EffectMode fallback = off}) {
    switch (name) {
      case 'power':
        return energy;
      case 'bars':
        return wavelength;
      default:
        return values.firstWhere(
          (e) => e.name == name,
          orElse: () => fallback,
        );
    }
  }
}

/// Local preset/scene persisted independently of Home Assistant.
class ScenePreset {
  const ScenePreset({
    required this.id,
    required this.name,
    required this.roomId,
    required this.color,
    this.brightness = 200,
    this.colorTempKelvin = 3000,
    this.effectMode = EffectMode.off,
  });

  final String id;
  final String name;
  final String roomId;
  final RgbColor color;
  final int brightness;
  final int colorTempKelvin;
  final EffectMode effectMode;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'roomId': roomId,
        'color': color.toList(),
        'brightness': brightness,
        'colorTempKelvin': colorTempKelvin,
        'effectMode': effectMode.name,
      };

  factory ScenePreset.fromJson(Map<String, dynamic> json) => ScenePreset(
        id: json['id'] as String,
        name: json['name'] as String,
        roomId: json['roomId'] as String,
        color: json['color'] is List
            ? RgbColor.fromJson(json['color'] as List)
            : RgbColor.warmWhite,
        brightness: (json['brightness'] as num?)?.toInt() ?? 200,
        colorTempKelvin: (json['colorTempKelvin'] as num?)?.toInt() ?? 3000,
        effectMode: EffectMode.fromName(json['effectMode'] as String?),
      );
}
