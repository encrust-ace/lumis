import 'package:flutter_test/flutter_test.dart';
import 'package:lumis/app/lumis_app.dart';
import 'package:lumis/core/engine/lumis_engine.dart';
import 'package:lumis/data/registry/device_registry.dart';
import 'package:lumis/features/rooms/room_controller.dart';

void main() {
  testWidgets('Lumis renders rooms and navigates to Effects & Diagnostics',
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
    expect(find.text('Desk'), findsOneWidget);
    expect(find.text('Desk Bias Strip'), findsOneWidget);

    await tester.tap(find.text('Effects'));
    await tester.pumpAndSettle();
    expect(find.text('Audio-Reactive Stream'), findsOneWidget);

    await tester.tap(find.text('Diagnostics'));
    await tester.pumpAndSettle();
    expect(find.text('DEVICE HEALTH'), findsOneWidget);

    await controller.engine.dispose();
    await controller.dispose();
  });
}
