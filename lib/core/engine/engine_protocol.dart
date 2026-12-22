import 'dart:typed_data';

import '../models/color.dart';
import '../models/scene.dart';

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
/// (~10–15 Hz) so diagnostics and live preview never bog down widget trees.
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
  });

  final int? targetFps;
  final EffectMode? effectMode;
  final RgbColor? primaryColor;
  final int? brightness;
  final bool? liveUdpEnabled;
  final List<StreamTarget>? targets;
}

final class ShutdownEngineCommand extends EngineCommand {
  const ShutdownEngineCommand();
}
