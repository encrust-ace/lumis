import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lumis/data/registry/device_registry.dart';
import 'package:lumis/data/registry/seed_data.dart';

void main() {
  test('JsonFileDeviceRegistry atomically saves and reloads snapshot', () async {
    final tempDir = await Directory.systemTemp.createTemp('lumis_registry_');
    try {
      final file = File('${tempDir.path}/registry.json');
      final store = JsonFileDeviceRegistry(file);

      expect(await store.load(), isNull);

      final seed = createSeedRegistry();
      await store.save(seed);

      final loaded = await store.load();
      expect(loaded, isNotNull);
      expect(loaded!.rooms.length, seed.rooms.length);
      expect(loaded.devices.length, seed.devices.length);
      expect(loaded.scenes.length, seed.scenes.length);
      expect(loaded.devices.first.id, seed.devices.first.id);
      expect(
        loaded.devices.first.capabilities.pixelCount,
        seed.devices.first.capabilities.pixelCount,
      );
    } finally {
      await tempDir.delete(recursive: true);
    }
  });
}
