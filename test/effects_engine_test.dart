import 'package:flutter_test/flutter_test.dart';
import 'package:lumis/core/engine/audio_source.dart';
import 'package:lumis/core/engine/effects.dart';
import 'package:lumis/core/models/color.dart';
import 'package:lumis/core/models/scene.dart';

void main() {
  group('EffectRenderer', () {
    const renderer = EffectRenderer();
    final audio = SyntheticAudioSource().sample(0.25);

    test('off mode fills buffer with zeros', () {
      final out = renderer.render(
        mode: EffectMode.off,
        pixelCount: 16,
        audio: audio,
        primaryColor: RgbColor.white,
        brightness: 255,
        elapsedSeconds: 0.25,
      );
      expect(out.length, 48);
      expect(out.every((b) => b == 0), isTrue);
    });

    test('solid mode respects brightness scaling', () {
      final out = renderer.render(
        mode: EffectMode.solid,
        pixelCount: 4,
        audio: audio,
        primaryColor: const RgbColor(200, 100, 50),
        brightness: 255,
        elapsedSeconds: 0,
      );
      expect(out.sublist(0, 3), [200, 100, 50]);
      expect(out.sublist(9, 12), [200, 100, 50]);
    });

    test('spectrum mode renders non-empty RGB frame', () {
      final out = renderer.render(
        mode: EffectMode.spectrum,
        pixelCount: 30,
        audio: audio,
        primaryColor: const RgbColor(72, 180, 255),
        brightness: 220,
        elapsedSeconds: 0.25,
      );
      expect(out.length, 90);
      expect(out.any((b) => b > 0), isTrue);
    });
  });
}
