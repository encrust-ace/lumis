import 'package:flutter_test/flutter_test.dart';
import 'package:lumis/core/drivers/lan_scanner.dart';
import 'package:lumis/core/engine/lumis_engine.dart';
import 'package:lumis/core/engine/screen_sync_sampler.dart';
import 'package:lumis/core/models/device.dart';
import 'package:lumis/core/models/scene.dart';
import 'package:lumis/data/registry/device_registry.dart';
import 'package:lumis/features/effects/monitor_sync_controller.dart';
import 'package:lumis/features/lights/lights_controller.dart';

void main() {
  test('RoomController supports full room and device CRUD with persistence',
      () async {
    final store = InMemoryDeviceRegistry();
    final controller = RoomController(
      registry: store,
      engine: LumisEngineController(spawnIsolate: false),
      useMockDrivers: true,
    );
    await controller.init();

    expect(controller.rooms, isEmpty);
    expect(controller.devices, isEmpty);

    final room = await controller.addRoom('Studio');
    expect(controller.rooms.single.name, 'Studio');

    await controller.renameRoom(room.id, 'Office');
    expect(controller.rooms.single.name, 'Office');

    const device = LightDevice(
      id: 'wled_office',
      name: 'Office Strip',
      roomId: 'studio',
      protocol: LightProtocol.wled,
      host: '192.168.1.50',
      streamingEnabled: true,
      capabilities: DeviceCapabilities(supportsDdp: true, pixelCount: 90),
    );
    await controller.addDevice(device);
    expect(controller.devices.single.name, 'Office Strip');
    expect(controller.streamTargets.single.pixelCount, 90);

    await controller.updateDevice(
      controller.devices.single.copyWith(name: 'Renamed Strip'),
    );
    expect(controller.devices.single.name, 'Renamed Strip');

    final bedroom = await controller.addRoom('Bedroom');
    await controller.moveDeviceToRoom('wled_office', bedroom.id);
    expect(controller.devices.single.roomId, bedroom.id);
    expect(controller.devicesForRoom(room.id), isEmpty);
    expect(controller.devicesForRoom(bedroom.id).single.id, 'wled_office');

    await controller.removeDevice('wled_office');
    expect(controller.devices, isEmpty);
    expect(controller.streamTargets, isEmpty);

    await controller.removeRoom(bedroom.id);
    await controller.removeRoom(room.id);
    expect(controller.rooms, isEmpty);

    await controller.engine.dispose();
    await controller.dispose();
  });

  test('LanScanner.filterNewDevices deduplicates by IP and MAC', () {
    const existing = [
      LightDevice(
        id: 'd1',
        name: 'Existing WLED',
        roomId: 'r1',
        protocol: LightProtocol.wled,
        host: '192.168.1.40',
        macAddress: 'AA:BB:CC:DD:EE:01',
      ),
    ];
    const candidates = [
      // Same IP
      LightDevice(
        id: 'c1',
        name: 'Dup IP',
        roomId: 'r1',
        protocol: LightProtocol.wled,
        host: '192.168.1.40',
      ),
      // Same MAC (different formatting)
      LightDevice(
        id: 'c2',
        name: 'Dup MAC',
        roomId: 'r1',
        protocol: LightProtocol.wled,
        host: '192.168.1.99',
        macAddress: 'aabbccddee01',
      ),
      // Brand new WiZ
      LightDevice(
        id: 'c3',
        name: 'New WiZ',
        roomId: 'r1',
        protocol: LightProtocol.wiz,
        host: '192.168.1.55',
        macAddress: 'AA:BB:CC:DD:EE:02',
      ),
    ];

    final filtered = LanScanner.filterNewDevices(candidates, existing);
    expect(filtered.length, 1);
    expect(filtered.single.id, 'c3');
  });

  test('RoomController exports and imports JSON backup (replace & merge)',
      () async {
    final controller = RoomController(
      registry: InMemoryDeviceRegistry(),
      engine: LumisEngineController(spawnIsolate: false),
      useMockDrivers: true,
    );
    await controller.init();
    final room = await controller.addRoom('Desk');
    await controller.addDevice(
      LightDevice(
        id: 'wled_desk',
        name: 'Desk Strip',
        roomId: room.id,
        protocol: LightProtocol.wled,
        host: '192.168.1.41',
        capabilities: const DeviceCapabilities(supportsDdp: true, pixelCount: 60),
      ),
    );

    final exported = controller.exportRegistryJson();
    expect(exported, contains('Desk Strip'));

    // Replace import into fresh controller
    final restored = RoomController(
      registry: InMemoryDeviceRegistry(),
      engine: LumisEngineController(spawnIsolate: false),
      useMockDrivers: true,
    );
    await restored.init();
    final err = await restored.importRegistryJson(exported, merge: false);
    expect(err, isNull);
    expect(restored.rooms.single.name, 'Desk');
    expect(restored.devices.single.name, 'Desk Strip');

    // Merge import adds new room without dropping existing
    final mergeErr = await restored.importRegistryJson(
      '{"rooms":[{"id":"living","name":"Living","sortOrder":1}],"devices":[]}',
      merge: true,
    );
    expect(mergeErr, isNull);
    expect(restored.rooms.length, 2);
    expect(restored.devices.length, 1);

    // Invalid JSON rejected cleanly
    expect(await restored.importRegistryJson('not json'), isNotNull);

    // Unknown protocol rejected without modifying existing data
    expect(
      await restored.importRegistryJson(
        '{"schemaVersion":1,"rooms":[{"id":"r1","name":"R1"}],"devices":[{"id":"d1","name":"Bad","roomId":"r1","protocol":"zigbee","host":"192.168.1.9"}]}',
      ),
      contains('invalid protocol'),
    );
    // Dangling roomId rejected
    expect(
      await restored.importRegistryJson(
        '{"schemaVersion":1,"rooms":[],"devices":[{"id":"d1","name":"Orphan","roomId":"missing","protocol":"wled","host":"192.168.1.9"}]}',
      ),
      contains('unknown room'),
    );
    // Unsupported schemaVersion rejected
    expect(
      await restored.importRegistryJson(
        '{"schemaVersion":99,"rooms":[],"devices":[]}',
      ),
      contains('schemaVersion'),
    );
    // Bad port rejected
    expect(
      await restored.importRegistryJson(
        '{"schemaVersion":1,"rooms":[{"id":"r1","name":"R1"}],"devices":[{"id":"d1","name":"BadPort","roomId":"r1","protocol":"wled","host":"192.168.1.9","port":99999}]}',
      ),
      contains('invalid port'),
    );
    // Original data remained untouched after all rejected imports
    expect(restored.rooms.length, 2);
    expect(restored.devices.length, 1);

    // Full backup including monitorSync + effectSettings round-trips cleanly
    final msSrc = MonitorSyncController(enablePlatformChannels: false);
    await msSrc.addOrUpdateTarget(
      const SyncZoneTarget(
        deviceId: 'wled_desk',
        name: 'Desk Strip',
        protocol: LightProtocol.wled,
        host: '192.168.1.41',
        ledCount: 60,
        role: SyncZoneRole.leftWing,
        brightnessScale: 0.7,
        feel: SyncResponseFeel.soft,
      ),
    );
    await msSrc.setRemoteHost('192.168.1.20');
    controller.setEffectMode(EffectMode.energy);
    controller.setGradientId('jungle');
    controller.setBlur(2.2);

    final fullJson = controller.exportRegistryJson(monitorSync: msSrc);
    expect(fullJson, contains('monitorSync'));
    expect(fullJson, contains('effectSettings'));
    expect(fullJson, contains('192.168.1.20'));

    final msDst = MonitorSyncController(enablePlatformChannels: false);
    final fullErr = await restored.importRegistryJson(
      fullJson,
      merge: false,
      monitorSync: msDst,
    );
    expect(fullErr, isNull);
    expect(restored.activeEffect, EffectMode.energy);
    expect(restored.gradientId, 'jungle');
    expect(restored.blur, 2.2);
    expect(msDst.config.remoteHost, '192.168.1.20');
    expect(msDst.config.targets.single.role, SyncZoneRole.leftWing);

    // Invalid monitorSync rejected atomically
    expect(
      await restored.importRegistryJson(
        '{"schemaVersion":1,"rooms":[],"devices":[],"monitorSync":{"fps":999}}',
        monitorSync: msDst,
      ),
      contains('monitorSync.fps'),
    );
    expect(msDst.config.targets.length, 1);

    await msSrc.dispose();
    await msDst.dispose();

    await controller.engine.dispose();
    await controller.dispose();
    await restored.engine.dispose();
    await restored.dispose();
  });

  test('LanScanner.parseEspHomeName detects ESPHome web_server pages', () {
    expect(
      LanScanner.parseEspHomeName(
        '<!DOCTYPE html><html><head><title>Hall Uplight</title></head><body><esp-app></esp-app></body></html>',
      ),
      'Hall Uplight',
    );
    expect(
      LanScanner.parseEspHomeName('<html><title>Router</title></html>'),
      isNull,
    );
  });

  test('LanScanner.parseEspHomeLightFromEvents filters to light entities', () {
    const sensorOnly = '''
event: ping
data: {"title":"Temp Node","comment":""}
event: state
data: {"id":"sensor-temperature","name":"Room Temp","value":24.5}
''';
    expect(LanScanner.parseEspHomeLightFromEvents(sensorOnly), isNull);

    const withLight = '''
event: ping
data: {"title":"Bedroom Node"}
event: state
data: {"id":"sensor-rssi","name":"WiFi Signal","value":-52}
event: state
data: {"id":"light-bedside_strip","name":"Bedside Strip","state":"ON"}
''';
    final parsed = LanScanner.parseEspHomeLightFromEvents(withLight);
    expect(parsed, isNotNull);
    expect(parsed!.$1, 'bedside_strip');
    expect(parsed.$2, 'Bedside Strip');

    // Modern ESPHome v2/v3 format: "id":"light/Light", "domain":"light"
    const modernCerebro = '''
event: ping
data: {"title":"Cerebro","comment":"","ota":true,"log":true,"lang":"en","uptime":33515}
event: state
data: {"id":"light/Light","domain":"light","name":"Light","state":"OFF","brightness":255,"color":{"r":255,"g":255,"b":255}}
''';
    final cerebro = LanScanner.parseEspHomeLightFromEvents(modernCerebro);
    expect(cerebro, isNotNull);
    expect(cerebro!.$1, 'Light');
    expect(cerebro.$2, 'Cerebro');
  });
}
