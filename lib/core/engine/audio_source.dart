import 'dart:math' as math;
import 'dart:typed_data';

import 'audio_frame.dart';

/// Platform-aware audio capture contract.
///
/// - **Linux (Arch/Wayland/PipeWire):** Implement with PipeWire/PulseAudio
///   monitor source (`pw-cat` / native FFI `libpipewire-0.3`).
/// - **Android:** Optional microphone capture (`AudioRecord`) — do not rely on
///   restricted system-audio capture.
abstract class AudioSource {
  String get name;
  bool get isPlatformLiveCapture;
  AudioMetrics sample(double elapsedSeconds);
  void dispose() {}
}

/// Deterministic synthetic audio analyzer for running and testing the
/// Isolate pipeline before wiring PipeWire or Android mic hooks.
class SyntheticAudioSource implements AudioSource {
  SyntheticAudioSource({this.bandCount = 16});

  final int bandCount;

  @override
  String get name => 'Synthetic Monitor (Test)';

  @override
  bool get isPlatformLiveCapture => false;

  @override
  AudioMetrics sample(double t) {
    final bands = Float32List(bandCount);
    final beatPhase = (t * 2.0) % 1.0; // 120 BPM synthetic pulse
    final beat = math.exp(-beatPhase * 7.5);
    var sum = 0.0;

    for (var i = 0; i < bandCount; i++) {
      final pos = i / math.max(1, bandCount - 1);
      final bassWeight = math.exp(-pos * 3.0) * beat;
      final wave = 0.5 + 0.5 * math.sin(t * (2.6 + i * 0.45) + i * 0.6);
      final value = (0.12 + wave * 0.52 + bassWeight * 0.45).clamp(0.0, 1.0);
      bands[i] = value;
      sum += value;
    }

    return AudioMetrics(
      bands: bands,
      energy: (sum / bandCount).clamp(0.0, 1.0),
      beat: beat.clamp(0.0, 1.0),
      timestampUs: (t * 1e6).round(),
    );
  }

  @override
  void dispose() {}
}
