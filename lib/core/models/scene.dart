import 'color.dart';

/// Real-time LedFx-grade audio-reactive effects rendered in the DSP Isolate.
enum EffectMode {
  scroll('Scroll', 'Bass/mid/high RGB pulses scrolling outward with blur', true),
  energy('Energy', 'Symmetrical RGB energy bars with smooth diffusion', true),
  wavelength('Wavelength', 'Perceptual mel spectrum mapped across gradient', true),
  power('Power', 'Beat-reactive energy bar with white transient sparks', true),
  bars('Bars', 'Equalizer spectrum bars with gradient coloring', true),
  beatPulse('Beat Pulse', 'Snap-attack radial beat flash with smooth decay', true),
  fade('Gradient Fade', 'Smooth flowing multi-stop gradient (no audio)', false),
  solid('Single Color', 'Steady solid color wash', false),
  off('Off', 'Blackout all streaming targets', false);

  const EffectMode(this.label, this.description, this.isAudioReactive);
  final String label;
  final String description;
  final bool isAudioReactive;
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
