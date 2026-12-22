import 'dart:typed_data';

/// Normalized audio metrics extracted by platform capture (Linux PipeWire/
/// PulseAudio monitor, Android optional microphone, or synthetic test source).
class AudioMetrics {
  const AudioMetrics({
    required this.bands,
    required this.energy,
    required this.beat,
    required this.timestampUs,
  });

  /// Normalized FFT energy bins (0.0..1.0), ordered bass -> treble.
  final Float32List bands;

  /// Overall RMS/energy level (0.0..1.0).
  final double energy;

  /// Beat onset strength (0.0..1.0).
  final double beat;

  /// Monotonic capture timestamp in microseconds.
  final int timestampUs;

  static AudioMetrics silent() => AudioMetrics(
        bands: Float32List(16),
        energy: 0.0,
        beat: 0.0,
        timestampUs: 0,
      );
}
