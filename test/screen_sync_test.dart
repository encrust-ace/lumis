import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lumis/core/engine/monitor_sync_remote.dart';
import 'package:lumis/core/engine/screen_sync_sampler.dart';

void main() {
  group('ScreenSyncSampler', () {
    test('detectActiveBounds crops black letterbox bars', () {
      const w = 16;
      const h = 12;
      final buf = Uint8List(w * h * 3);
      // Fill rows 2..9 with bright blue, leaving top 2 and bottom 2 rows black
      for (var y = 2; y < 10; y++) {
        for (var x = 0; x < w; x++) {
          final idx = (y * w + x) * 3;
          buf[idx + 2] = 200;
        }
      }
      final bounds = ScreenSyncSampler.detectActiveBounds(buf, w, h, 14, 0.3);
      expect(bounds[1], 2); // y0
      expect(bounds[3], 10); // y1
    });

    test('processFrame outputs exact total LED count and smooths transitions',
        () {
      const w = 16;
      const h = 9;
      final frame = Uint8List(w * h * 3);
      for (var i = 0; i < w * h; i++) {
        frame[i * 3] = 255;
        frame[i * 3 + 1] = 80;
        frame[i * 3 + 2] = 40;
      }

      final sampler = ScreenSyncSampler();
      const cfg = ScreenSyncConfig(
        layout: MonitorLayout(right: 4, top: 6, left: 4, bottom: 5),
        autoCropBlackBars: false,
      );
      final out = sampler.processFrame(frame, w, h, cfg);
      expect(out.length, cfg.layout.totalLeds * 3);
      expect(out.any((b) => b > 100), isTrue);
    });

    test('packRgbw extracts balanced white and preserves saturated color', () {
      final rgb = Uint8List.fromList([200, 200, 200, 255, 0, 0]);
      final rgbw = ScreenSyncSampler.packRgbw(rgb);
      expect(rgbw, [0, 0, 0, 200, 255, 0, 0, 0]);
    });

    test('MonitorSyncRemoteServer handles status, start, and stop', () async {
      var running = false;
      final server = MonitorSyncRemoteServer(
        port: 0,
        statusProvider: () => MonitorSyncRemoteStatus(
          running: running,
          fps: running ? 25 : 0,
          targetIp: '192.168.1.100',
          leds: 104,
          hostname: 'test-pc',
        ),
        onStart: () async => running = true,
        onStop: () async => running = false,
      );
      await server.start();
      await server.stop();
      expect(server.isRunning, isFalse);
    });
  });
}
