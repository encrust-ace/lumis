import 'package:flutter_test/flutter_test.dart';
import 'package:lumis/core/drivers/lan_scanner.dart';
import 'package:lumis/core/engine/lumis_engine.dart';
import 'package:lumis/core/models/device.dart';
import 'package:lumis/data/registry/device_registry.dart';
import 'package:lumis/features/effects/monitor_sync_controller.dart';
import 'package:lumis/features/lights/lights_controller.dart';

void main() {
  test('Controller supports device CRUD with persistence', () async {
    final registry = InMemoryDeviceRegistry();
    final controller = RoomController(
      registry: registry,
      engine: LumisEngineController(spawnIsolate: false),
      useMockDrivers: true,
    );
    await controller.init();

    const strip = LightDevice(
      id: 'wled_studio',
      name: 'Studio Strip',
      protocol: LightProtocol.wled,
      host: '192.168.1.41',
      streamingEnabled: true,
      capabilities: DeviceCapabilities(
        supportsRgb: true,
        supportsEffects: true,
        supportsDdp: true,
        pixelCount: 90,
      ),
    );
    await controller.addDevice(strip);
    expect(controller.devices.length, 1);
    expect(controller.streamTargets.length, 1);

    await controller.updateDevice(strip.copyWith(name: 'Desk LED'));
    expect(controller.devices.single.name, 'Desk LED');

    await controller.removeDevice('wled_studio');
    expect(controller.devices, isEmpty);

    await controller.engine.dispose();
    await controller.dispose();
  });

  test('LanScanner.filterNewDevices deduplicates by IP and MAC', () {
    const existing = [
      LightDevice(
        id: 'wled_1',
        name: 'Existing WLED',
        protocol: LightProtocol.wled,
        host: '192.168.1.41',
        macAddress: 'AA:BB:CC:DD:EE:01',
      ),
    ];

    const candidates = [
      LightDevice(
        id: 'c1',
        name: 'Dup IP',
        protocol: LightProtocol.wled,
        host: '192.168.1.41',
      ),
      LightDevice(
        id: 'c2',
        name: 'Dup MAC',
        protocol: LightProtocol.wled,
        host: '192.168.1.99',
        macAddress: 'aabbccddee01',
      ),
      LightDevice(
        id: 'c3',
        name: 'New ESPHome',
        protocol: LightProtocol.esphome,
        host: '192.168.1.55',
        macAddress: 'AA:BB:CC:DD:EE:02',
      ),
    ];

    final filtered = LanScanner.filterNewDevices(candidates, existing);
    expect(filtered.length, 1);
    expect(filtered.single.id, 'c3');
  });

  test('Controller exports and imports trimmed JSON backup', () async {
    final controller = RoomController(
      registry: InMemoryDeviceRegistry(),
      engine: LumisEngineController(spawnIsolate: false),
      useMockDrivers: true,
    );
    await controller.init();
    await controller.addDevice(
      const LightDevice(
        id: 'wled_desk',
        name: 'Desk Strip',
        protocol: LightProtocol.wled,
        host: '192.168.1.41',
        streamingEnabled: true,
        capabilities: DeviceCapabilities(supportsDdp: true, pixelCount: 60),
      ),
    );

    final msSrc = MonitorSyncController(enablePlatformChannels: false);
    final exported = controller.exportRegistryJson(monitorSync: msSrc);
    expect(exported.contains('"rooms"'), isFalse);
    expect(exported.contains('"scenes"'), isFalse);

    final restored = RoomController(
      registry: InMemoryDeviceRegistry(),
      engine: LumisEngineController(spawnIsolate: false),
      useMockDrivers: true,
    );
    await restored.init();
    expect(await restored.importRegistryJson(exported, merge: false), isNull);
    expect(restored.devices.single.name, 'Desk Strip');

    // Merge import adds new device without dropping existing
    expect(
      await restored.importRegistryJson(
        '{"devices":[{"id":"esphome_bed","name":"Bed Strip","protocol":"esphome","host":"192.168.1.55"}]}',
        merge: true,
      ),
      isNull,
    );
    expect(restored.devices.length, 2);

    // Invalid JSON / schema / port rejected atomically
    expect(await restored.importRegistryJson('not json'), isNotNull);
    expect(
      await restored.importRegistryJson('{"schemaVersion":99,"devices":[]}'),
      contains('schemaVersion'),
    );
    expect(
      await restored.importRegistryJson(
        '{"schemaVersion":1,"devices":[{"id":"d1","name":"Bad","protocol":"zigbee","host":"192.168.1.9"}]}',
      ),
      contains('invalid protocol'),
    );
    expect(
      await restored.importRegistryJson(
        '{"schemaVersion":1,"devices":[{"id":"d1","name":"BadPort","protocol":"wled","host":"192.168.1.9","port":99999}]}',
      ),
      contains('invalid port'),
    );
    expect(restored.devices.length, 2);

    await controller.engine.dispose();
    await controller.dispose();
    await restored.engine.dispose();
    await restored.dispose();
  });

  test('LanScanner.parseEspHomeName detects ESPHome web_server pages', () {
    expect(
      LanScanner.parseEspHomeName(
        '<!DOCTYPE html><html><body><esp-app></esp-app></body></html>',
      ),
      isNotNull,
    );
    expect(LanScanner.parseEspHomeName('<html><body>Hello</body></html>'), isNull);
  });

  test('LanScanner.parseEspHomeLightFromEvents filters to light entities', () {
    const sse = '''
data: {"id":"sensor-temp","name":"Temperature","state":"24.5"}
data: {"id":"light-desk_strip","name":"Desk Strip","state":"ON"}
''';
    final light = LanScanner.parseEspHomeLightFromEvents(sse);
    expect(light, isNotNull);
    expect(light!.$1, 'desk_strip');
    expect(light.$2, 'Desk Strip');
  });
}
