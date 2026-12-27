import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lumis/core/engine/monitor_sync_remote.dart';
import 'package:lumis/core/engine/screen_sync_sampler.dart';
import 'package:lumis/core/models/device.dart';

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

    test('processZone samples left/right stands, wings, and ambient separately',
        () {
      const w = 20;
      const h = 10;
      final frame = Uint8List(w * h * 3);
      // Left half pure red, right half pure blue
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final idx = (y * w + x) * 3;
          if (x < w ~/ 2) {
            frame[idx] = 255;
          } else {
            frame[idx + 2] = 255;
          }
        }
      }

      const cfg = ScreenSyncConfig(autoCropBlackBars: false, gamma: 1.0);
      final leftWing = ScreenSyncSampler().processZone(
        frame,
        w,
        h,
        cfg,
        const SyncZoneTarget(
          deviceId: 'lw',
          name: 'Left Desk',
          protocol: LightProtocol.wled,
          host: '192.168.1.2',
          ledCount: 10,
          role: SyncZoneRole.leftWing,
          brightnessScale: 0.7,
          feel: SyncResponseFeel.soft,
        ),
      );
      expect(leftWing.length, 30);
      // Monitor-facing end (last LED) is brightest red; far end tapers smoothly.
      expect(leftWing[27], greaterThan(leftWing[29]));
      expect(leftWing[27], greaterThan(leftWing[0]));

      final rightStand = ScreenSyncSampler().processZone(
        frame,
        w,
        h,
        cfg,
        const SyncZoneTarget(
          deviceId: 'rs',
          name: 'Right Stand',
          protocol: LightProtocol.wled,
          host: '192.168.1.3',
          ledCount: 8,
          role: SyncZoneRole.rightStand,
          brightnessScale: 0.85,
          feel: SyncResponseFeel.balanced,
        ),
      );
      expect(rightStand.length, 24);
      expect(rightStand[2], greaterThan(rightStand[0])); // predominantly blue
    });

    test('ScreenSyncConfig migrates legacy single-strip JSON into perimeter target',
        () {
      final cfg = ScreenSyncConfig.fromJson({
        'wled_ip': '192.168.168.100',
        'layout': {'right': 19, 'top': 36, 'left': 19, 'bottom': 30},
      });
      expect(cfg.targets.length, 1);
      expect(cfg.targets.single.role, SyncZoneRole.perimeter);
      expect(cfg.targets.single.host, '192.168.168.100');
      expect(cfg.targets.single.ledCount, 104);
    });

    test('timeAdjustedAlpha scales smoothly with frame delta time', () {
      final a25 = ScreenSyncSampler.timeAdjustedAlpha(0.5, 0.04);
      final a12 = ScreenSyncSampler.timeAdjustedAlpha(0.5, 0.08);
      final a50 = ScreenSyncSampler.timeAdjustedAlpha(0.5, 0.02);
      expect(a25, closeTo(0.5, 1e-6));
      expect(a12, closeTo(0.75, 1e-6));
      expect(a50, lessThan(a25));
    });

    test('antiFlicker deadband ignores micro-shimmer on static scenes', () {
      const w = 8;
      const h = 4;
      Uint8List solidFrame(int r, int g, int b) {
        final f = Uint8List(w * h * 3);
        for (var i = 0; i < w * h; i++) {
          f[i * 3] = r;
          f[i * 3 + 1] = g;
          f[i * 3 + 2] = b;
        }
        return f;
      }

      final sampler = ScreenSyncSampler();
      const cfg = ScreenSyncConfig(
        layout: MonitorLayout(right: 1, top: 1, left: 1, bottom: 1),
        autoCropBlackBars: false,
        gamma: 1.0,
        saturationBoost: 1.0,
        antiFlicker: true,
        deadband: 4.0,
      );

      final first = sampler.processFrame(solidFrame(100, 100, 100), w, h, cfg);
      final jitter = sampler.processFrame(solidFrame(102, 98, 101), w, h, cfg);
      expect(jitter, equals(first));
    });

    test('ScreenSyncConfig persists antiFlicker, deadband, and minBacklight',
        () {
      const orig = ScreenSyncConfig(
        antiFlicker: false,
        deadband: 5.5,
        minBacklight: 0.12,
      );
      final roundtrip = ScreenSyncConfig.fromJson(orig.toJson());
      expect(roundtrip.antiFlicker, isFalse);
      expect(roundtrip.deadband, closeTo(5.5, 1e-6));
      expect(roundtrip.minBacklight, closeTo(0.12, 1e-6));
    });

    test('withIntensity applies Ambilight presets and roundtrips JSON', () {
      const base = ScreenSyncConfig();
      final subtle = base.withIntensity(SyncIntensity.subtle);
      expect(subtle.intensity, SyncIntensity.subtle);
      expect(subtle.brightness, SyncIntensity.subtle.brightness);
      expect(subtle.smoothing, SyncIntensity.subtle.smoothing);
      expect(subtle.antiFlicker, isTrue);

      final intense = subtle.withIntensity(SyncIntensity.intense);
      expect(intense.intensity, SyncIntensity.intense);
      expect(intense.antiFlicker, isFalse);
      expect(intense.saturationBoost, SyncIntensity.intense.saturationBoost);

      final roundtrip = ScreenSyncConfig.fromJson(intense.toJson());
      expect(roundtrip.intensity, SyncIntensity.intense);
    });

    test('MonitorSyncRemoteServer & Client fetch and update config over HTTP',
        () async {
      var cfg = const ScreenSyncConfig(fps: 30, intensity: SyncIntensity.high);
      final server = MonitorSyncRemoteServer(
        port: 41891,
        statusProvider: () => const MonitorSyncRemoteStatus(
          running: false,
          fps: 0,
          targetIp: '192.168.1.100',
          leds: 104,
          hostname: 'test-pc',
        ),
        onStart: () async {},
        onStop: () async {},
        configProvider: () => cfg.toJson(),
        onUpdateConfig: (json) async {
          cfg = ScreenSyncConfig.fromJson(json);
          return cfg.toJson();
        },
      );
      await server.start();
      try {
        final client = MonitorSyncRemoteClient(port: 41891);
        final fetched = await client.fetchConfig('127.0.0.1');
        expect(fetched, isNotNull);
        expect(ScreenSyncConfig.fromJson(fetched!).fps, 30);

        final next = cfg.withIntensity(SyncIntensity.subtle).copyWith(fps: 20);
        final updated = await client.updateConfig('127.0.0.1', next.toJson());
        expect(updated, isNotNull);
        expect(cfg.intensity, SyncIntensity.subtle);
        expect(cfg.fps, 20);
      } finally {
        await server.stop();
      }
    });
  });
}
