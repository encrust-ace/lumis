import 'dart:typed_data';

import '../models/color.dart';
import '../models/scene.dart';

/// Active audio capture mode feeding the DSP Isolate.
enum AudioInputMode {
  /// Real microphone capture on Android (`AudioRecord` + 16-band FFT).
  liveMic('Live Mic', 'Reads your device microphone in real time'),

  /// Deterministic synthetic wave for previewing effects without audio.
  synthetic('Test Signal', 'Built-in 120 BPM preview wave');

  const AudioInputMode(this.label, this.description);
  final String label;
  final String description;
}

/// How audio input levels are normalized inside the DSP Isolate.
enum GainMode {
  /// Dynamically tracks peak energy and gently boosts quiet audio while
  /// preventing loud drops from clipping to solid white.
  auto('Auto (AGC)', 'Automatically adapts to quiet and loud tracks'),

  /// Uses a fixed user-chosen multiplier and noise gate.
  manual('Manual', 'Fixed sensitivity and noise gate');

  const GainMode(this.label, this.description);
  final String label;
  final String description;
}

/// Immutable streaming target sent into the DSP Isolate.
class StreamTarget {
  const StreamTarget({
    required this.deviceId,
    required this.host,
    required this.port,
    required this.pixelCount,
  });

  final String deviceId;
  final String host;
  final int port;
  final int pixelCount;
}

/// Telemetry emitted from the DSP Isolate back to the UI at a throttled rate
/// (~12 Hz) so diagnostics and live preview never bog down widget trees.
class EngineTelemetry {
  const EngineTelemetry({
    required this.running,
    required this.targetFps,
    required this.actualFps,
    required this.packetsPerSecond,
    required this.droppedFrames,
    required this.totalPacketsSent,
    required this.energy,
    required this.beat,
    required this.activeEffect,
    required this.previewRgb,
    required this.nativeDspLoaded,
    this.audioSourceName = 'Live Mic',
    this.audioInputMode = AudioInputMode.liveMic,
    this.gainMode = GainMode.auto,
    this.appliedGain = 1.0,
    this.targetCount = 0,
  });

  final bool running;
  final int targetFps;
  final double actualFps;
  final double packetsPerSecond;
  final int droppedFrames;
  final int totalPacketsSent;
  final double energy;
  final double beat;
  final EffectMode activeEffect;

  /// Compact downsampled RGB8 strip preview (e.g. 48 pixels * 3 bytes).
  final Uint8List previewRgb;

  final bool nativeDspLoaded;
  final String audioSourceName;
  final AudioInputMode audioInputMode;
  final GainMode gainMode;

  /// Current effective gain multiplier applied by AGC or manual setting.
  final double appliedGain;

  /// Number of enabled DDP streaming targets receiving frames.
  final int targetCount;

  static EngineTelemetry idle() => EngineTelemetry(
        running: false,
        targetFps: 45,
        actualFps: 0,
        packetsPerSecond: 0,
        droppedFrames: 0,
        totalPacketsSent: 0,
        energy: 0,
        beat: 0,
        activeEffect: EffectMode.off,
        previewRgb: Uint8List(48 * 3),
        nativeDspLoaded: false,
      );
}

sealed class EngineCommand {
  const EngineCommand();
}

final class StartEngineCommand extends EngineCommand {
  const StartEngineCommand();
}

final class StopEngineCommand extends EngineCommand {
  const StopEngineCommand();
}

final class ConfigureEngineCommand extends EngineCommand {
  const ConfigureEngineCommand({
    this.targetFps,
    this.effectMode,
    this.primaryColor,
    this.brightness,
    this.targets,
    this.audioInputMode,
    this.gainMode,
    this.manualGain,
    this.noiseGate,
    this.gradientId,
    this.mirror,
    this.blur,
    this.decay,
    this.speed,
  });

  final int? targetFps;
  final EffectMode? effectMode;
  final RgbColor? primaryColor;
  final int? brightness;
  final List<StreamTarget>? targets;
  final AudioInputMode? audioInputMode;
  final GainMode? gainMode;
  final double? manualGain;
  final double? noiseGate;
  final String? gradientId;
  final bool? mirror;
  final double? blur;
  final double? decay;
  final double? speed;
}

/// Pushes a live FFT/energy/beat frame captured by the platform audio bridge
/// into the DSP Isolate.
final class ExternalAudioFrameCommand extends EngineCommand {
  const ExternalAudioFrameCommand({
    required this.bands,
    required this.energy,
    required this.beat,
  });

  final Float32List bands;
  final double energy;
  final double beat;
}

final class ShutdownEngineCommand extends EngineCommand {
  const ShutdownEngineCommand();
}
