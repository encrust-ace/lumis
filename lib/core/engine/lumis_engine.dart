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
/// automatically captures live Android microphone FFT frames **only** when a
/// music-reactive effect is selected and running.
class LumisEngineController {
  LumisEngineController({this.spawnIsolate = true});

  static const _audioMethodChannel = MethodChannel('uk.encrustace.lumis/audio');
  static const _audioEventChannel =
      EventChannel('uk.encrustace.lumis/audio_stream');

  final bool spawnIsolate;

  final ValueNotifier<EngineTelemetry> telemetry = ValueNotifier(
    EngineTelemetry.idle(),
  );

  /// User-facing microphone status message (e.g. permission denied or no mic).
  final ValueNotifier<String?> micStatusMessage = ValueNotifier(null);

  /// Optional callback invoked when the user taps an action on the Android
  /// Screen Sync / PC media status notification.
  void Function(String action)? onStatusNotificationAction;

  /// Whether a live microphone is available (checked on Linux desktop).
  final ValueNotifier<bool> hasMic = ValueNotifier(true);

  Isolate? _isolate;
  SendPort? _workerPort;
  ReceivePort? _receivePort;
  StreamSubscription<dynamic>? _sub;
  StreamSubscription<dynamic>? _micSub;
  bool _initialized = false;
  bool _running = false;
  EffectMode _effectMode = EffectMode.scroll;

  bool get isInitialized => _initialized;

  Future<void> init({
    int targetFps = 30,
    EffectMode effectMode = EffectMode.scroll,
    RgbColor primaryColor = const RgbColor(72, 180, 255),
    int brightness = 210,
    List<StreamTarget> targets = const [],
  }) async {
    if (_initialized) return;
    _effectMode = effectMode;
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

    if (Platform.isAndroid) {
      _audioMethodChannel.setMethodCallHandler((call) async {
        if (call.method == 'onStreamStoppedFromNotification') {
          await stop();
        } else if (call.method == 'onStatusNotificationAction') {
          final action = call.arguments as String?;
          if (action != null) onStatusNotificationAction?.call(action);
        }
      });
    } else if (Platform.isLinux) {
      try {
        final detected =
            await _audioMethodChannel.invokeMethod<bool>('hasMicDevice');
        hasMic.value = detected ?? false;
        if (!hasMic.value) {
          micStatusMessage.value = 'No microphone detected on this desktop.';
        }
      } catch (_) {
        hasMic.value = false;
      }
    }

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
    );
  }

  /// Requests microphone permission (Android) or checks device (Linux).
  Future<bool> requestMicPermission() async {
    if (!Platform.isAndroid && !Platform.isLinux) return false;
    try {
      final granted = await _audioMethodChannel.invokeMethod<bool>(
        'requestMicPermission',
      );
      final ok = granted ?? false;
      if (Platform.isLinux) hasMic.value = ok;
      micStatusMessage.value = ok
          ? null
          : (Platform.isLinux
              ? 'No microphone detected on this desktop.'
              : 'Microphone permission denied — tap Start to retry.');
      return ok;
    } catch (_) {
      micStatusMessage.value = 'Microphone unavailable on this device.';
      return false;
    }
  }

  Future<void> start() async {
    _running = true;
    await _syncMicWithEffect();
    _workerPort?.send(const StartEngineCommand());
  }

  Future<void> stop() async {
    _running = false;
    await _stopAndroidMic();
    await _stopForegroundService();
    _workerPort?.send(const StopEngineCommand());
  }

  Future<void> _startForegroundService() async {
    if (!Platform.isAndroid) return;
    try {
      await _audioMethodChannel.invokeMethod<bool>(
        'startStreamService',
        {'withMic': _effectMode.isAudioReactive && _micSub != null},
      );
    } catch (_) {
      // Non-fatal if background restriction blocks foreground service.
    }
  }

  Future<void> _stopForegroundService() async {
    if (!Platform.isAndroid) return;
    try {
      await _audioMethodChannel.invokeMethod<bool>('stopStreamService');
    } catch (_) {
      // Ignore stop failures during teardown.
    }
  }

  /// Updates (or clears) the single dynamic Android status notification so
  /// Lumis never shows duplicate notifications.
  void updateStatusNotification({
    required bool audioStreaming,
    required bool screenSyncActive,
    required bool hasMedia,
    required bool isPlaying,
    String title = '',
    String artist = '',
  }) {
    if (!spawnIsolate || !Platform.isAndroid) return;
    _audioMethodChannel.invokeMethod<bool>(
      'updateStatusNotification',
      {
        'audioStreaming': audioStreaming,
        'screenSyncActive': screenSyncActive,
        'hasMedia': hasMedia,
        'isPlaying': isPlaying,
        'title': title,
        'artist': artist,
      },
    ).catchError((_) => false);
  }

  /// Re-binds the UDP/DDP socket after screen unlock or Wi-Fi reconnect.
  void rebindUdpSocket() => _workerPort?.send(const RebindUdpSocketCommand());

  /// Automatically starts or stops the microphone based on whether the active
  /// effect is music-reactive and the stream is running.
  Future<void> _syncMicWithEffect() async {
    if (!spawnIsolate || (!Platform.isAndroid && !Platform.isLinux)) return;
    if (_running && _effectMode.isAudioReactive) {
      await _startAndroidMic();
      if (Platform.isAndroid) await _startForegroundService();
    } else {
      await _stopAndroidMic();
      if (_running && Platform.isAndroid) {
        await _startForegroundService();
      }
    }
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
    if (!spawnIsolate || (!Platform.isAndroid && !Platform.isLinux)) return;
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
    GainMode? gainMode,
    double? manualGain,
    double? noiseGate,
    String? gradientId,
    bool? mirror,
    double? blur,
    double? decay,
    double? speed,
  }) {
    if (effectMode != null && effectMode != _effectMode) {
      _effectMode = effectMode;
      unawaited(_syncMicWithEffect());
    }
    _workerPort?.send(
      ConfigureEngineCommand(
        targetFps: targetFps,
        effectMode: effectMode,
        primaryColor: primaryColor,
        brightness: brightness,
        targets: targets,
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
    await _stopForegroundService();
    _workerPort?.send(const ShutdownEngineCommand());
    await _sub?.cancel();
    _receivePort?.close();
    _isolate?.kill(priority: Isolate.beforeNextEvent);
    _isolate = null;
    _workerPort = null;
    _initialized = false;
    micStatusMessage.dispose();
    hasMic.dispose();
    telemetry.dispose();
  }
}
