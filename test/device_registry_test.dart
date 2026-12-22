import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lumis/core/models/device.dart';
import 'package:lumis/core/models/scene.dart';
import 'package:lumis/core/models/color.dart';
import 'package:lumis/data/registry/device_registry.dart';

void main() {
  test('JsonFileDeviceRegistry atomically saves and reloads snapshot', () async {
    final tempDir = await Directory.systemTemp.createTemp('lumis_registry_');
    try {
      final file = File('${tempDir.path}/registry.json');
      final store = JsonFileDeviceRegistry(file);

      expect(await store.load(), isNull);

      final snapshot = RegistrySnapshot(
        rooms: const [RoomRecord(id: 'studio', name: 'Studio', sortOrder: 0)],
        devices: const [
          LightDevice(
            id: 'wled_test',
            name: 'Studio Strip',
            roomId: 'studio',
            protocol: LightProtocol.wled,
            host: '192.168.1.41',
            capabilities: DeviceCapabilities(
              supportsRgb: true,
              supportsDdp: true,
              pixelCount: 120,
            ),
          ),
        ],
        scenes: const [
          ScenePreset(
            id: 's1',
            name: 'Focus',
            roomId: 'studio',
            color: RgbColor(200, 224, 255),
          ),
        ],
      );

      await store.save(snapshot);

      final loaded = await store.load();
      expect(loaded, isNotNull);
      expect(loaded!.rooms.single.name, 'Studio');
      expect(loaded.devices.single.id, 'wled_test');
      expect(loaded.devices.single.capabilities.pixelCount, 120);
      expect(loaded.scenes.single.name, 'Focus');
    } finally {
      await tempDir.delete(recursive: true);
    }
  });
}
