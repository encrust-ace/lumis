import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../models/color.dart';
import '../models/scene.dart';
import 'engine_protocol.dart';
import 'engine_worker.dart';

/// UI-facing facade that owns the background DSP/streaming [Isolate].
///
/// Widgets only observe [telemetry] (`ValueListenable<EngineTelemetry>`) at a
/// throttled ~12 Hz cadence; no sockets or FFT math ever execute on the UI thread.
class LumisEngineController {
  LumisEngineController({this.spawnIsolate = true});

  final bool spawnIsolate;

  final ValueNotifier<EngineTelemetry> telemetry = ValueNotifier(
    EngineTelemetry.idle(),
  );

  Isolate? _isolate;
  SendPort? _workerPort;
  ReceivePort? _receivePort;
  StreamSubscription<dynamic>? _sub;
  bool _initialized = false;

  bool get isInitialized => _initialized;

  Future<void> init({
    int targetFps = 45,
    EffectMode effectMode = EffectMode.spectrum,
    RgbColor primaryColor = const RgbColor(72, 180, 255),
    int brightness = 210,
    bool liveUdpEnabled = false,
    List<StreamTarget> targets = const [],
  }) async {
    if (_initialized) return;
    if (!spawnIsolate) {
      _initialized = true;
      return;
    }
    _receivePort = ReceivePort();
    final portCompleter = Completer<SendPort>();

    _sub = _receivePort!.listen((message) {
      if (message is SendPort && !portCompleter.isCompleted) {
        portCompleter.complete(message);
      } else if (message is EngineTelemetry) {
        telemetry.value = message;
      }
    });

    _isolate = await Isolate.spawn(
      engineWorkerMain,
      _receivePort!.sendPort,
      debugName: 'lumis-dsp-engine',
    );
    _workerPort = await portCompleter.future;
    _initialized = true;

    configure(
      targetFps: targetFps,
      effectMode: effectMode,
      primaryColor: primaryColor,
      brightness: brightness,
      liveUdpEnabled: liveUdpEnabled,
      targets: targets,
    );
  }

  void start() => _workerPort?.send(const StartEngineCommand());

  void stop() => _workerPort?.send(const StopEngineCommand());

  void configure({
    int? targetFps,
    EffectMode? effectMode,
    RgbColor? primaryColor,
    int? brightness,
    bool? liveUdpEnabled,
    List<StreamTarget>? targets,
    GainMode? gainMode,
    double? manualGain,
    double? noiseGate,
  }) {
    _workerPort?.send(
      ConfigureEngineCommand(
        targetFps: targetFps,
        effectMode: effectMode,
        primaryColor: primaryColor,
        brightness: brightness,
        liveUdpEnabled: liveUdpEnabled,
        targets: targets,
        gainMode: gainMode,
        manualGain: manualGain,
        noiseGate: noiseGate,
      ),
    );
  }

  Future<void> dispose() async {
    _workerPort?.send(const ShutdownEngineCommand());
    await _sub?.cancel();
    _receivePort?.close();
    _isolate?.kill(priority: Isolate.beforeNextEvent);
    _isolate = null;
    _workerPort = null;
    _initialized = false;
    telemetry.dispose();
  }
}
