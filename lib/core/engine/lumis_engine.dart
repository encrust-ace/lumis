import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/color.dart';
import '../models/scene.dart';
import 'engine_protocol.dart';
import 'engine_worker.dart';

/// UI-facing facade that owns the background DSP/streaming [Isolate] and
/// bridges Android live microphone FFT frames into it.
///
/// Widgets only observe [telemetry] (`ValueListenable<EngineTelemetry>`) at a
/// throttled ~12 Hz cadence; no sockets or FFT math ever execute on the UI thread.
class LumisEngineController {
  LumisEngineController({this.spawnIsolate = true});

  static const _audioMethodChannel = MethodChannel('uk.encrustace.lumis/audio');
  static const _audioEventChannel =
      EventChannel('uk.encrustace.lumis/audio_stream');

  final bool spawnIsolate;

  final ValueNotifier<EngineTelemetry> telemetry = ValueNotifier(
    EngineTelemetry.idle(),
  );

  /// User-facing microphone status message (e.g. permission denied hint).
  final ValueNotifier<String?> micStatusMessage = ValueNotifier(null);

  Isolate? _isolate;
  SendPort? _workerPort;
  ReceivePort? _receivePort;
  StreamSubscription<dynamic>? _sub;
  StreamSubscription<dynamic>? _micSub;
  bool _initialized = false;
  bool _running = false;
  AudioInputMode _inputMode = AudioInputMode.liveMic;

  bool get isInitialized => _initialized;

  Future<void> init({
    int targetFps = 45,
    EffectMode effectMode = EffectMode.scroll,
    RgbColor primaryColor = const RgbColor(72, 180, 255),
    int brightness = 210,
    List<StreamTarget> targets = const [],
    AudioInputMode audioInputMode = AudioInputMode.liveMic,
  }) async {
    if (_initialized) return;
    _inputMode = audioInputMode;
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
      targets: targets,
      audioInputMode: audioInputMode,
    );
  }

  /// Requests microphone permission on Android (returns `true` if granted).
  Future<bool> requestMicPermission() async {
    if (!Platform.isAndroid) return false;
    try {
      final granted = await _audioMethodChannel.invokeMethod<bool>(
        'requestMicPermission',
      );
      final ok = granted ?? false;
      micStatusMessage.value =
          ok ? null : 'Microphone permission denied — tap Start to retry.';
      return ok;
    } catch (_) {
      micStatusMessage.value = 'Microphone unavailable on this device.';
      return false;
    }
  }

  Future<void> start() async {
    _running = true;
    if (_inputMode == AudioInputMode.liveMic && Platform.isAndroid) {
      final ok = await _startAndroidMic();
      if (!ok) {
        _running = false;
        return;
      }
    }
    _workerPort?.send(const StartEngineCommand());
  }

  Future<void> stop() async {
    _running = false;
    await _stopAndroidMic();
    _workerPort?.send(const StopEngineCommand());
  }

  Future<bool> _startAndroidMic() async {
    if (_micSub != null) return true;
    try {
      final has = await _audioMethodChannel.invokeMethod<bool>(
            'hasMicPermission',
          ) ??
          false;
      final granted = has ? true : await requestMicPermission();
      if (!granted) return false;

      _micSub = _audioEventChannel.receiveBroadcastStream().listen((event) {
        if (event is List && event.length >= 18) {
          final bands = Float32List(16);
          for (var i = 0; i < 16; i++) {
            bands[i] = (event[i] as num).toDouble();
          }
          final energy = (event[16] as num).toDouble();
          final beat = (event[17] as num).toDouble();
          _workerPort?.send(
            ExternalAudioFrameCommand(
              bands: bands,
              energy: energy,
              beat: beat,
            ),
          );
        }
      });

      await _audioMethodChannel.invokeMethod<bool>('startMicCapture');
      micStatusMessage.value = null;
      return true;
    } catch (e) {
      micStatusMessage.value = 'Mic capture failed: $e';
      await _stopAndroidMic();
      return false;
    }
  }

  Future<void> _stopAndroidMic() async {
    await _micSub?.cancel();
    _micSub = null;
    if (!Platform.isAndroid) return;
    try {
      await _audioMethodChannel.invokeMethod<bool>('stopMicCapture');
    } catch (_) {
      // Ignore stop failures during teardown.
    }
  }

  void configure({
    int? targetFps,
    EffectMode? effectMode,
    RgbColor? primaryColor,
    int? brightness,
    List<StreamTarget>? targets,
    AudioInputMode? audioInputMode,
    GainMode? gainMode,
    double? manualGain,
    double? noiseGate,
    String? gradientId,
    bool? mirror,
    double? blur,
    double? decay,
    double? speed,
  }) {
    if (audioInputMode != null && audioInputMode != _inputMode) {
      _inputMode = audioInputMode;
      if (_running) {
        if (_inputMode == AudioInputMode.liveMic && Platform.isAndroid) {
          unawaited(_startAndroidMic());
        } else {
          unawaited(_stopAndroidMic());
        }
      }
      if (_inputMode == AudioInputMode.synthetic) {
        micStatusMessage.value = null;
      }
    }
    _workerPort?.send(
      ConfigureEngineCommand(
        targetFps: targetFps,
        effectMode: effectMode,
        primaryColor: primaryColor,
        brightness: brightness,
        targets: targets,
        audioInputMode: audioInputMode,
        gainMode: gainMode,
        manualGain: manualGain,
        noiseGate: noiseGate,
        gradientId: gradientId,
        mirror: mirror,
        blur: blur,
        decay: decay,
        speed: speed,
      ),
    );
  }

  Future<void> dispose() async {
    await _stopAndroidMic();
    _workerPort?.send(const ShutdownEngineCommand());
    await _sub?.cancel();
    _receivePort?.close();
    _isolate?.kill(priority: Isolate.beforeNextEvent);
    _isolate = null;
    _workerPort = null;
    _initialized = false;
    micStatusMessage.dispose();
    telemetry.dispose();
  }
}
