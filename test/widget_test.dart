import 'package:flutter_test/flutter_test.dart';
import 'package:lumis/app/lumis_app.dart';
import 'package:lumis/core/engine/lumis_engine.dart';
import 'package:lumis/core/models/device.dart';
import 'package:lumis/data/registry/device_registry.dart';
import 'package:lumis/features/lights/lights_controller.dart';

void main() {
  testWidgets('Lumis opens on Effects with System device management',
      (WidgetTester tester) async {
    final controller = RoomController(
      registry: InMemoryDeviceRegistry(),
      engine: LumisEngineController(spawnIsolate: false),
      useMockDrivers: true,
    );
    await controller.init();

    await tester.pumpWidget(LumisApp(controller: controller));
    await tester.pumpAndSettle();

    expect(find.text('Lumis'), findsOneWidget);
    expect(find.text('Audio-Reactive Stream'), findsOneWidget);

    await controller.addRoom('Desk');
    await controller.addDevice(
      const LightDevice(
        id: 'wled_desk',
        name: 'Desk Strip',
        roomId: 'desk',
        protocol: LightProtocol.wled,
        host: '192.168.1.41',
        capabilities: DeviceCapabilities(supportsDdp: true, pixelCount: 60),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('System'));
    await tester.pumpAndSettle();
    expect(find.text('QUICK ACTIONS'), findsOneWidget);
    expect(find.text('Desk Strip'), findsOneWidget);

    await controller.engine.dispose();
    await controller.dispose();
  });
}
