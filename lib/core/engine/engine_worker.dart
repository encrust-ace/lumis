import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import '../drivers/ddp_packet.dart';
import '../models/color.dart';
import '../models/scene.dart';
import 'audio_frame.dart';
import 'effects.dart';
import 'engine_protocol.dart';
import 'native_dsp.dart';

/// Top-level entry point for the dedicated DSP & UDP/DDP streaming Isolate.
///
/// Guarantees strict isolation: all frame pacing, audio sampling, AGC/gain
/// math, effect rendering, DDP fragmentation, and `RawDatagramSocket` sends
/// stay off the UI thread.
Future<void> engineWorkerMain(SendPort uiPort) async {
  final commandPort = ReceivePort();
  uiPort.send(commandPort.sendPort);

  final previewRenderer = EffectRenderer();
  final Map<String, EffectRenderer> targetRenderers = {};
  final framer = DdpFramer();
  var e131Seq = 0;
  final nativeDsp = NativeDspBridge.tryLoad();

  bool running = false;
  int targetFps = 30;
  EffectMode activeEffect = EffectMode.scroll;
  RgbColor primaryColor = const RgbColor(72, 180, 255);
  int brightness = 210;
  List<StreamTarget> targets = const [];
  EffectParams effectParams = const EffectParams();

  AudioMetrics latestExternalAudio = AudioMetrics.silent();
  int lastExternalAudioUs = 0;
  // Peak-hold latch so fast drum transients arriving between 30 Hz ticks
  // are never dropped.
  double pendingBeat = 0.0;
  double pendingEnergy = 0.0;
  final Float32List pendingBands = Float32List(16);
  bool hasPendingAudio = false;

  GainMode gainMode = GainMode.auto;
  double manualGain = 1.0;
  double noiseGate = 0.05;
  double agcPeak = 0.5;
  double appliedGain = 1.0;

  RawDatagramSocket? udpSocket;
  Timer? tickTimer;
  final stopwatch = Stopwatch();
  int windowFrames = 0;
  int windowPackets = 0;
  int droppedFrames = 0;
  int totalPacketsSent = 0;
  int lastReportUs = 0;
  int lastTickUs = 0;
  int consecutiveSendFailures = 0;
  bool tickBusy = false;

  const previewPixels = 48;
  final previewBuffer = Uint8List(previewPixels * 3);
  final Map<String, Uint8List> targetBuffers = {};

  AudioMetrics processGain(AudioMetrics raw) {
    final peak = math.max(raw.energy, raw.beat);
    if (gainMode == GainMode.auto) {
      // Fast attack, snappy recovery envelope targeting ~0.82 peak headroom.
      if (peak > agcPeak) {
        agcPeak = agcPeak + (peak - agcPeak) * 0.45;
      } else {
        agcPeak = math.max(0.18, agcPeak * 0.985);
      }
      appliedGain = (0.82 / agcPeak).clamp(0.4, 3.5);
    } else {
      appliedGain = manualGain.clamp(0.2, 4.0);
    }

    double apply(double v) {
      final gated = v < noiseGate ? 0.0 : (v - noiseGate) / (1.0 - noiseGate);
      return (gated * appliedGain).clamp(0.0, 1.0);
    }

    final bands = Float32List(raw.bands.length);
    for (var i = 0; i < raw.bands.length; i++) {
      bands[i] = apply(raw.bands[i]);
    }
    // Keep beat onset ungated so crisp hits pop immediately.
    return AudioMetrics(
      bands: bands,
      energy: apply(raw.energy),
      beat: (raw.beat * appliedGain).clamp(0.0, 1.0),
      timestampUs: raw.timestampUs,
    );
  }

  Future<void> ensureSocket() async {
    if (udpSocket != null) return;
    try {
      udpSocket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    } catch (_) {
      udpSocket = null;
    }
  }

  void closeSocket() {
    udpSocket?.close();
    udpSocket = null;
  }

  Future<void> rebindSocket() async {
    closeSocket();
    consecutiveSendFailures = 0;
    await ensureSocket();
  }

  void sendTelemetry(double energy, double beat, int nowUs) {
    final elapsedUs = math.max(1, nowUs - lastReportUs);
    final actualFps = (windowFrames * 1e6) / elapsedUs;
    final pps = (windowPackets * 1e6) / elapsedUs;
    final sourceLabel = activeEffect.isAudioReactive
        ? (Platform.isAndroid ? 'Live Microphone (FFT)' : 'Live Input')
        : 'Mic paused (plain effect)';

    uiPort.send(
      EngineTelemetry(
        running: running,
        targetFps: targetFps,
        actualFps: running ? actualFps : 0,
        packetsPerSecond: running ? pps : 0,
        droppedFrames: droppedFrames,
        totalPacketsSent: totalPacketsSent,
        energy: energy,
        beat: beat,
        activeEffect: activeEffect,
        previewRgb: Uint8List.fromList(previewBuffer),
        nativeDspLoaded: nativeDsp.isLoaded,
        audioSourceName: sourceLabel,
        gainMode: gainMode,
        appliedGain: appliedGain,
        targetCount: targets.length,
      ),
    );

    windowFrames = 0;
    windowPackets = 0;
    lastReportUs = nowUs;
  }

  void stopLoop() {
    running = false;
    tickTimer?.cancel();
    tickTimer = null;
    sendTelemetry(0, 0, stopwatch.elapsedMicroseconds);
  }

  void startLoop() {
    tickTimer?.cancel();
    running = true;
    if (!stopwatch.isRunning) stopwatch.start();
    lastReportUs = stopwatch.elapsedMicroseconds;
    lastTickUs = lastReportUs;
    windowFrames = 0;
    windowPackets = 0;

    final intervalUs = (1e6 / targetFps.clamp(10, 120)).round();
    tickTimer = Timer.periodic(Duration(microseconds: intervalUs), (_) {
      if (!running || tickBusy) {
        if (tickBusy) droppedFrames++;
        return;
      }
      tickBusy = true;
      try {
        final nowUs = stopwatch.elapsedMicroseconds;
        final deltaUs = nowUs - lastTickUs;
        if (deltaUs > intervalUs * 2 && windowFrames > 0) {
          droppedFrames++;
        }
        lastTickUs = nowUs;

        final elapsedSeconds = nowUs / 1e6;
        final AudioMetrics audio;
        if (activeEffect.isAudioReactive) {
          final stale = (nowUs - lastExternalAudioUs) > 400000;
          final AudioMetrics rawAudio;
          if (stale) {
            rawAudio = AudioMetrics.silent();
          } else if (hasPendingAudio) {
            rawAudio = AudioMetrics(
              bands: Float32List.fromList(pendingBands),
              energy: pendingEnergy,
              beat: pendingBeat,
              timestampUs: nowUs,
            );
            pendingBeat = 0.0;
            pendingEnergy = 0.0;
            for (var i = 0; i < pendingBands.length; i++) {
              pendingBands[i] = 0.0;
            }
            hasPendingAudio = false;
          } else {
            rawAudio = latestExternalAudio;
          }
          audio = processGain(rawAudio);
        } else {
          audio = AudioMetrics.silent();
        }

        previewRenderer.render(
          mode: activeEffect,
          pixelCount: previewPixels,
          audio: audio,
          primaryColor: primaryColor,
          brightness: brightness,
          elapsedSeconds: elapsedSeconds,
          params: effectParams,
          outputBuffer: previewBuffer,
        );

        var framePackets = 0;
        for (final target in targets) {
          final buf = targetBuffers.putIfAbsent(
            target.deviceId,
            () => Uint8List(target.pixelCount * 3),
          );
          final pixelBuf = buf.length == target.pixelCount * 3
              ? buf
              : (targetBuffers[target.deviceId] =
                  Uint8List(target.pixelCount * 3));

          final targetRenderer = targetRenderers.putIfAbsent(
            target.deviceId,
            EffectRenderer.new,
          );
          targetRenderer.render(
            mode: activeEffect,
            pixelCount: target.pixelCount,
            audio: audio,
            primaryColor: primaryColor,
            brightness: brightness,
            elapsedSeconds: elapsedSeconds,
            params: effectParams,
            outputBuffer: pixelBuf,
          );

          final isDrgb = target.port == wledRealtimePort;
          final isE131 = target.port == e131DefaultPort;
          final List<Uint8List> rawPackets;
          if (isE131) {
            rawPackets = encodeE131Packets(
              pixelBuf,
              startUniverse: target.e131Universe,
              sequence: e131Seq++,
            );
          } else if (isDrgb) {
            rawPackets = [encodeDrgbPacket(pixelBuf)];
          } else {
            rawPackets = framer
                .frameRgb(pixelBuf)
                .map((p) => p.encode())
                .toList(growable: false);
          }
          if (udpSocket != null) {
            final addr = InternetAddress.tryParse(target.host);
            if (addr != null) {
              var hadFailure = false;
              for (final raw in rawPackets) {
                try {
                  final bytesSent =
                      udpSocket!.send(raw, addr, target.port);
                  if (bytesSent <= 0) hadFailure = true;
                } catch (_) {
                  hadFailure = true;
                }
              }
              if (hadFailure) {
                consecutiveSendFailures++;
                if (consecutiveSendFailures >= 3) {
                  // Android may have invalidated the UDP fd during screen lock
                  // or Wi-Fi doze — rebind automatically.
                  unawaited(rebindSocket());
                }
              } else {
                consecutiveSendFailures = 0;
              }
            }
          } else {
            unawaited(ensureSocket());
          }
          framePackets += rawPackets.length;
        }

        windowFrames++;
        windowPackets += framePackets;
        totalPacketsSent += framePackets;

        // Throttle telemetry to ~12 Hz to keep the UI isolate relaxed.
        if (nowUs - lastReportUs >= 85000) {
          sendTelemetry(audio.energy, audio.beat, nowUs);
        }
      } finally {
        tickBusy = false;
      }
    });
  }

  await for (final message in commandPort) {
    if (message is ExternalAudioFrameCommand) {
      final now = stopwatch.elapsedMicroseconds;
      latestExternalAudio = AudioMetrics(
        bands: message.bands,
        energy: message.energy,
        beat: message.beat,
        timestampUs: now,
      );
      lastExternalAudioUs = now;
      if (message.beat > pendingBeat) pendingBeat = message.beat;
      if (message.energy > pendingEnergy) pendingEnergy = message.energy;
      final n = math.min(pendingBands.length, message.bands.length);
      for (var i = 0; i < n; i++) {
        if (message.bands[i] > pendingBands[i]) {
          pendingBands[i] = message.bands[i];
        }
      }
      hasPendingAudio = true;
    } else if (message is StartEngineCommand) {
      await ensureSocket();
      startLoop();
    } else if (message is StopEngineCommand) {
      stopLoop();
    } else if (message is ConfigureEngineCommand) {
      final fpsChanged =
          message.targetFps != null && message.targetFps != targetFps;
      if (message.targetFps != null) {
        targetFps = message.targetFps!.clamp(10, 40);
      }
      if (message.effectMode != null) activeEffect = message.effectMode!;
      if (message.primaryColor != null) primaryColor = message.primaryColor!;
      if (message.brightness != null) {
        brightness = message.brightness!.clamp(0, 255);
      }
      if (message.targets != null) {
        targets = message.targets!;
      }
      if (message.gainMode != null) gainMode = message.gainMode!;
      if (message.manualGain != null) {
        manualGain = message.manualGain!.clamp(0.2, 4.0);
      }
      if (message.noiseGate != null) {
        noiseGate = message.noiseGate!.clamp(0.0, 0.4);
      }
      if (message.gradientId != null ||
          message.mirror != null ||
          message.blur != null ||
          message.decay != null ||
          message.speed != null) {
        effectParams = EffectParams(
          gradientId: message.gradientId ?? effectParams.gradientId,
          mirror: message.mirror ?? effectParams.mirror,
          blur: message.blur ?? effectParams.blur,
          decay: message.decay ?? effectParams.decay,
          speed: message.speed ?? effectParams.speed,
        );
      }
      if (running && fpsChanged) {
        startLoop();
      } else if (!running) {
        sendTelemetry(0, 0, stopwatch.elapsedMicroseconds);
      }
    } else if (message is RebindUdpSocketCommand) {
      await rebindSocket();
    } else if (message is ShutdownEngineCommand) {
      stopLoop();
      closeSocket();
      commandPort.close();
      break;
    }
  }
}
