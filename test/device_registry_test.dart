import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lumis/core/engine/lumis_engine.dart';
import 'package:lumis/core/engine/screen_sync_sampler.dart';
import 'package:lumis/core/models/color.dart';
import 'package:lumis/core/models/device.dart';
import 'package:lumis/data/registry/device_registry.dart';
import 'package:lumis/features/effects/monitor_sync_controller.dart';
import 'package:lumis/features/lights/lights_controller.dart';

void main() {
  test('JsonFileDeviceRegistry atomically saves and reloads devices', () async {
    final tmpDir = await Directory.systemTemp.createTemp('lumis_registry_test');
    addTearDown(() async {
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    });

    final store = JsonFileDeviceRegistry(File('${tmpDir.path}/devices.json'));
    final snapshot = RegistrySnapshot(
      devices: const [
        LightDevice(
          id: 'wled_desk',
          name: 'Desk Strip',
          protocol: LightProtocol.wled,
          host: '192.168.1.50',
          streamingEnabled: true,
          capabilities: DeviceCapabilities(
            supportsRgb: true,
            supportsEffects: true,
            supportsDdp: true,
            pixelCount: 120,
          ),
          state: LightState(
            isOn: true,
            brightness: 200,
            color: RgbColor(72, 180, 255),
          ),
        ),
      ],
    );

    await store.save(snapshot);
    final loaded = await store.load();
    expect(loaded, isNotNull);
    expect(loaded!.devices.length, 1);
    expect(loaded.devices.single.name, 'Desk Strip');
    expect(loaded.devices.single.capabilities.pixelCount, 120);
  });

  test('cross-device sync preserves streamProtocol, e131Universe, and custom gradients', () async {
    final source = RoomController(
      registry: InMemoryDeviceRegistry(),
      engine: LumisEngineController(),
      useMockDrivers: true,
    );
    final peer = RoomController(
      registry: InMemoryDeviceRegistry(),
      engine: LumisEngineController(),
      useMockDrivers: true,
    );
    addTearDown(() async {
      await source.dispose();
      await peer.dispose();
    });

    await source.addDevice(
      const LightDevice(
        id: 'esp_e131',
        name: 'Wall E1.31',
        protocol: LightProtocol.esphome,
        host: '192.168.1.128',
        streamingEnabled: true,
        capabilities: DeviceCapabilities(
          supportsRgb: true,
          supportsDdp: true,
          streamProtocol: StreamProtocol.e131,
          e131Universe: 3,
          pixelCount: 200,
        ),
      ),
    );
    await source.addDevice(
      const LightDevice(
        id: 'esp_drgb',
        name: 'Desk DRGB',
        protocol: LightProtocol.esphome,
        host: '192.168.1.205',
        streamingEnabled: true,
        capabilities: DeviceCapabilities(
          supportsRgb: true,
          supportsDdp: true,
          streamProtocol: StreamProtocol.wledUdp,
          pixelCount: 60,
        ),
      ),
    );
    source.saveCustomGradient(
      name: 'Cyber Sunset',
      stops: const [
        RgbColor(255, 40, 120),
        RgbColor(60, 180, 255),
      ],
    );

    final payload = source.exportSyncPayload();
    final applied = await peer.applySyncPayload(payload);
    expect(applied, isTrue);

    final e131Dev = peer.devices.firstWhere((d) => d.id == 'esp_e131');
    expect(e131Dev.capabilities.streamProtocol, StreamProtocol.e131);
    expect(e131Dev.capabilities.e131Universe, 3);
    expect(e131Dev.ddpPort, 5568);

    final drgbDev = peer.devices.firstWhere((d) => d.id == 'esp_drgb');
    expect(drgbDev.capabilities.streamProtocol, StreamProtocol.wledUdp);
    expect(drgbDev.ddpPort, 21324);

    expect(peer.customGradients.length, 1);
    expect(peer.customGradients.single.name, 'Cyber Sunset');
    expect(peer.gradientId, source.gradientId);

    // Older revision must be ignored.
    final staleApplied = await peer.applySyncPayload({
      'updatedAtMs': (payload['updatedAtMs'] as int) - 10,
      'json': payload['json'],
    });
    expect(staleApplied, isFalse);

    // Monitor Sync target stays aligned with System -> Devices.
    final monitorSync = MonitorSyncController(enablePlatformChannels: false);
    addTearDown(monitorSync.dispose);
    await monitorSync.addOrUpdateTarget(
      const SyncZoneTarget(
        deviceId: 'esp_e131',
        name: 'Old Name',
        protocol: LightProtocol.esphome,
        host: '192.168.1.99',
        port: 4048,
        e131Universe: 1,
        ledCount: 30,
      ),
    );
    monitorSync.syncFromDevices(peer.devices);
    await Future<void>.delayed(Duration.zero);
    final synced = monitorSync.config.targets.single;
    expect(synced.name, 'Wall E1.31');
    expect(synced.host, '192.168.1.128');
    expect(synced.port, 5568);
    expect(synced.e131Universe, 3);
    expect(synced.ledCount, 200);
  });
}
