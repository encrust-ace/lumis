import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app/lumis_app.dart';
import 'app/system_theme.dart';
import 'core/engine/lumis_engine.dart';
import 'data/registry/device_registry.dart';
import 'features/effects/monitor_sync_controller.dart';
import 'features/lights/lights_controller.dart';
import 'features/remote/remote_controller.dart';

const _storageChannel = MethodChannel('uk.encrustace.lumis/storage');

Future<File> _resolveRegistryFile() async {
  if (Platform.isAndroid) {
    try {
      final filesDir = await _storageChannel.invokeMethod<String>('getFilesDir');
      if (filesDir != null && filesDir.isNotEmpty) {
        return File('$filesDir/lumis/registry.json');
      }
    } catch (_) {
      // Fall through to XDG / temp fallback if platform channel is unavailable.
    }
  }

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

  final registryFile = await _resolveRegistryFile();
  final monitorSyncFile = File('${registryFile.parent.path}/monitor_sync.json');
  final remoteFile = File('${registryFile.parent.path}/remote_pc.json');

  final systemTheme = SystemThemeController();
  final controller = RoomController(
    registry: JsonFileDeviceRegistry(registryFile),
    engine: LumisEngineController(),
    useMockDrivers: false,
  );
  final monitorSync = MonitorSyncController(configFile: monitorSyncFile);
  final remote = RemoteController(configFile: remoteFile);

  await systemTheme.init();
  await controller.init();
  await monitorSync.init();
  await remote.init();

  runApp(
    LumisApp(
      controller: controller,
      monitorSync: monitorSync,
      remote: remote,
      systemTheme: systemTheme,
    ),
  );
}
