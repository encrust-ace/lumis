import 'color.dart';

/// Audio-reactive / real-time effect modes rendered in the DSP Isolate.
enum EffectMode {
  off('Off', 'Static device state'),
  solid('Solid Wash', 'Steady color wash across all pixels'),
  spectrum('Spectrum', 'FFT band gradient mapped along the strip'),
  energyPulse('Energy Pulse', 'Beat-triggered radial brightness pulse'),
  vuMeter('VU Meter', 'Center-out audio energy bar');

  const EffectMode(this.label, this.description);
  final String label;
  final String description;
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
        effectMode: EffectMode.values.firstWhere(
          (e) => e.name == json['effectMode'],
          orElse: () => EffectMode.off,
        ),
      );
}
