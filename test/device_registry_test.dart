import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lumis/core/models/color.dart';
import 'package:lumis/core/models/device.dart';
import 'package:lumis/data/registry/device_registry.dart';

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
}
