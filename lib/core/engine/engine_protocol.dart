import 'dart:typed_data';

import '../models/color.dart';
import '../models/scene.dart';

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
    this.audioSourceName = 'Synthetic Monitor (Test)',
    this.gainMode = GainMode.auto,
    this.appliedGain = 1.0,
    this.targetCount = 0,
    this.liveUdpEnabled = false,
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
  final GainMode gainMode;

  /// Current effective gain multiplier applied by AGC or manual setting.
  final double appliedGain;

  /// Number of enabled DDP streaming targets receiving frames.
  final int targetCount;
  final bool liveUdpEnabled;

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
    this.liveUdpEnabled,
    this.targets,
    this.gainMode,
    this.manualGain,
    this.noiseGate,
  });

  final int? targetFps;
  final EffectMode? effectMode;
  final RgbColor? primaryColor;
  final int? brightness;
  final bool? liveUdpEnabled;
  final List<StreamTarget>? targets;
  final GainMode? gainMode;
  final double? manualGain;
  final double? noiseGate;
}

final class ShutdownEngineCommand extends EngineCommand {
  const ShutdownEngineCommand();
}
