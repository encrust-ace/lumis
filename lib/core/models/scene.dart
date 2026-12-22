import 'color.dart';

/// Real-time LedFx-grade audio-reactive effects rendered in the DSP Isolate.
enum EffectMode {
  scroll('Scroll', 'Bass/mid/high RGB pulses scrolling outward with blur'),
  energy('Energy', 'Symmetrical RGB energy bars with smooth diffusion'),
  wavelength('Wavelength', 'Perceptual mel spectrum mapped across gradient'),
  power('Power', 'Beat-reactive energy bar with white transient sparks'),
  bars('Bars', 'Equalizer spectrum bars with gradient coloring'),
  beatPulse('Beat Pulse', 'Snap-attack radial beat flash with smooth decay'),
  fade('Gradient Fade', 'Flowing multi-stop gradient reactive to energy'),
  solid('Single Color', 'Steady or gently pulsing color wash'),
  off('Off', 'Blackout all streaming targets');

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
