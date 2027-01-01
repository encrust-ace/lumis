import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../drivers/ddp_packet.dart';
import '../models/device.dart';
import 'screen_sync_sampler.dart';

/// Commands sent from the UI isolate to the Monitor Sync worker isolate.
sealed class MonitorSyncWorkerCmd {}

class MonitorSyncConfigCmd extends MonitorSyncWorkerCmd {
  MonitorSyncConfigCmd(this.configJson);
  final Map<String, dynamic> configJson;
}

class MonitorSyncFrameCmd extends MonitorSyncWorkerCmd {
  MonitorSyncFrameCmd(this.data);
  final TransferableTypedData data;
}

class MonitorSyncStopCmd extends MonitorSyncWorkerCmd {}

/// Snapshot sent back to the UI isolate at ~10–12 Hz for live preview & FPS.
class MonitorSyncWorkerStats {
  MonitorSyncWorkerStats({
    required this.fps,
    required this.previews,
  });

  final double fps;
  final Map<String, Uint8List> previews;
}

/// Entrypoint for the dedicated Monitor Sync processing & UDP isolate.
///
/// Keeps all edge sampling, Gamma LUT, temporal smoothing, DDP packet framing,
/// and UDP socket I/O completely off the Flutter UI thread.
Future<void> monitorSyncWorkerEntry(SendPort replyTo) async {
  final inbox = ReceivePort();
  replyTo.send(inbox.sendPort);

  final samplers = <String, ScreenSyncSampler>{};
  final latestPreviews = <String, Uint8List>{};
  final framer = DdpFramer();
  var e131Seq = 0;
  final sw = Stopwatch()..start();

  RawDatagramSocket? udpSocket;
  try {
    udpSocket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  } catch (_) {}

  var config = const ScreenSyncConfig();
  var lastFrameUs = 0;
  var lastPreviewUs = 0;
  var lastFpsUs = sw.elapsedMicroseconds;
  var frameCount = 0;
  var actualFps = 0.0;

  void processFrame(Uint8List frame) {
    final nowUs = sw.elapsedMicroseconds;
    final dtSeconds = lastFrameUs == 0
        ? (1.0 / (config.fps > 0 ? config.fps : 30))
        : ((nowUs - lastFrameUs) / 1e6).clamp(0.005, 0.25);
    lastFrameUs = nowUs;

    for (final target in config.targets) {
      if (!target.enabled) continue;
      final sampler = samplers.putIfAbsent(
        target.deviceId,
        ScreenSyncSampler.new,
      );
      final rgb = sampler.processZone(
        frame,
        config.sampleW,
        config.sampleH,
        config,
        target,
        dtSeconds: dtSeconds,
      );
      if (rgb.isEmpty) continue;
      latestPreviews[target.deviceId] = rgb;

      final addr = InternetAddress.tryParse(target.host.trim());
      if (udpSocket == null || addr == null) continue;

      if (target.protocol == LightProtocol.wled ||
          target.protocol == LightProtocol.esphome) {
        if (target.port == e131DefaultPort) {
          final pkts = encodeE131Packets(
            rgb,
            startUniverse: target.e131Universe,
            sequence: e131Seq++,
          );
          for (final raw in pkts) {
            try {
              udpSocket.send(raw, addr, target.port);
            } catch (_) {}
          }
        } else if (target.port == wledRealtimePort) {
          try {
            udpSocket.send(encodeDrgbPacket(rgb), addr, target.port);
          } catch (_) {}
        } else {
          final useRgbw = config.rgbwDdp && target.protocol == LightProtocol.wled;
          final payload = useRgbw ? ScreenSyncSampler.packRgbw(rgb) : rgb;
          final packets = framer.frameRgb(payload);
          for (final pkt in packets) {
            try {
              udpSocket.send(pkt.encode(), addr, target.port);
            } catch (_) {}
          }
        }
      }
    }

    frameCount++;
    if (nowUs - lastFpsUs >= 500000) {
      final elapsedUs = nowUs - lastFpsUs;
      actualFps = (frameCount * 1e6) / (elapsedUs == 0 ? 1 : elapsedUs);
      frameCount = 0;
      lastFpsUs = nowUs;
    }

    // Throttle UI preview snapshots to ~12 Hz to keep the UI silky smooth.
    if (nowUs - lastPreviewUs >= 85000) {
      lastPreviewUs = nowUs;
      final copy = <String, Uint8List>{
        for (final e in latestPreviews.entries)
          e.key: Uint8List.fromList(e.value),
      };
      replyTo.send(MonitorSyncWorkerStats(fps: actualFps, previews: copy));
    }
  }

  await for (final msg in inbox) {
    if (msg is MonitorSyncConfigCmd) {
      config = ScreenSyncConfig.fromJson(msg.configJson);
      for (final s in samplers.values) {
        s.reset();
      }
      final activeIds = config.targets.map((t) => t.deviceId).toSet();
      latestPreviews.removeWhere((id, _) => !activeIds.contains(id));
      samplers.removeWhere((id, _) => !activeIds.contains(id));
    } else if (msg is MonitorSyncFrameCmd) {
      processFrame(msg.data.materialize().asUint8List());
    } else if (msg is MonitorSyncStopCmd) {
      break;
    }
  }

  udpSocket?.close();
  inbox.close();
}
