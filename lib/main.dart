import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'app/lumis_app.dart';
import 'core/engine/lumis_engine.dart';
import 'data/registry/device_registry.dart';
import 'features/rooms/room_controller.dart';

File _defaultRegistryFile() {
  final xdg = Platform.environment['XDG_DATA_HOME'];
  if (xdg != null && xdg.isNotEmpty) {
    return File('$xdg/lumis/registry.json');
  }
  final home = Platform.environment['HOME'];
  if (home != null && home.isNotEmpty) {
    return File('$home/.local/share/lumis/registry.json');
  }
  return File('${Directory.systemTemp.path}/lumis/registry.json');
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final controller = RoomController(
    registry: JsonFileDeviceRegistry(_defaultRegistryFile()),
    engine: LumisEngineController(),
    useMockDrivers: false,
  );
  await controller.init();

  runApp(LumisApp(controller: controller));
}
