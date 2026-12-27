import 'package:flutter_test/flutter_test.dart';
import 'package:lumis/core/engine/audio_source.dart';
import 'package:lumis/core/engine/effects.dart';
import 'package:lumis/core/engine/gradients.dart';
import 'package:lumis/core/models/color.dart';
import 'package:lumis/core/models/scene.dart';

void main() {
  group('EffectRenderer (LedFx-grade)', () {
    final audio = SyntheticAudioSource().sample(0.25);

    test('off mode fills buffer with zeros', () {
      final renderer = EffectRenderer();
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

    test('all LedFx effects render valid non-empty RGB frames', () {
      for (final mode in EffectMode.values) {
        if (mode == EffectMode.off) continue;
        final renderer = EffectRenderer();
        final out = renderer.render(
          mode: mode,
          pixelCount: 60,
          audio: audio,
          primaryColor: const RgbColor(72, 180, 255),
          brightness: 230,
          elapsedSeconds: 0.4,
          params: const EffectParams(
            gradientId: 'blade',
            mirror: true,
            blur: 1.5,
            decay: 0.85,
            speed: 1.2,
          ),
        );
        expect(out.length, 180, reason: 'mode=$mode');
        expect(out.any((b) => b > 0), isTrue, reason: 'mode=$mode');
      }
    });

    test('scroll effect advances smoothly across frames', () {
      final renderer = EffectRenderer();
      final frame1 = renderer.render(
        mode: EffectMode.scroll,
        pixelCount: 40,
        audio: audio,
        primaryColor: RgbColor.white,
        brightness: 255,
        elapsedSeconds: 0.0,
        params: const EffectParams(mirror: true, blur: 1.0, speed: 1.5),
      );
      final frame2 = renderer.render(
        mode: EffectMode.scroll,
        pixelCount: 40,
        audio: audio,
        primaryColor: RgbColor.white,
        brightness: 255,
        elapsedSeconds: 0.04,
        params: const EffectParams(mirror: true, blur: 1.0, speed: 1.5),
      );
      expect(frame1.any((b) => b > 0), isTrue);
      expect(frame2, isNot(equals(frame1)));
    });

    test('LedFxGradients LUT covers all gradients and wraps cleanly', () {
      for (final g in LedFxGradients.all) {
        final a = g.sample(0.0);
        final b = g.sample(1.0);
        expect(a, equals(b));
      }
      expect(LedFxGradients.byId('missing').id, LedFxGradients.all.first.id);
    });

    test('density parity across short WS2811 (20 px) and dense WS2812 (144 px)',
        () {
      for (final mode in EffectMode.values.where((m) => m.isAudioReactive)) {
        for (final count in [1, 20, 144]) {
          final renderer = EffectRenderer();
          final out = renderer.render(
            mode: mode,
            pixelCount: count,
            audio: audio,
            primaryColor: const RgbColor(255, 120, 60),
            brightness: 220,
            elapsedSeconds: 0.35,
            params: const EffectParams(blur: 2.0, speed: 1.0, decay: 0.85),
          );
          expect(out.length, count * 3, reason: 'mode=$mode count=$count');
          expect(out.any((b) => b > 0), isTrue, reason: 'mode=$mode count=$count');
        }
      }
    });
  });
}
