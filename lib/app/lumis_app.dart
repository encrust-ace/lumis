import 'package:material_ui/material_ui.dart';

import '../core/haptics/lumis_haptics.dart';
import '../features/diagnostics/diagnostics_screen.dart';
import '../features/effects/effects_screen.dart';
import '../features/effects/monitor_sync_controller.dart';
import '../features/rooms/device_dialogs.dart';
import '../features/rooms/room_controller.dart';
import '../features/rooms/rooms_screen.dart';
import 'theme.dart';

class LumisApp extends StatelessWidget {
  const LumisApp({
    super.key,
    required this.controller,
    this.monitorSync,
  });

  final RoomController controller;
  final MonitorSyncController? monitorSync;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Lumis',
      debugShowCheckedModeBanner: false,
      theme: LumisTheme.dark(),
      home: _LumisShell(controller: controller, monitorSync: monitorSync),
    );
  }
}

class _LumisShell extends StatefulWidget {
  const _LumisShell({required this.controller, this.monitorSync});

  final RoomController controller;
  final MonitorSyncController? monitorSync;

  @override
  State<_LumisShell> createState() => _LumisShellState();
}

class _LumisShellState extends State<_LumisShell> with WidgetsBindingObserver {
  int _index = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Android can invalidate UDP sockets during screen lock / Wi-Fi doze.
      widget.controller.engine.rebindUdpSocket();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final wide = MediaQuery.sizeOf(context).width >= 760;
        final body = switch (_index) {
          0 => RoomsScreen(controller: widget.controller),
          1 => EffectsScreen(
            controller: widget.controller,
            monitorSync: widget.monitorSync,
          ),
          _ => DiagnosticsScreen(controller: widget.controller),
        };

        return Scaffold(
          appBar: AppBar(
            title: Row(
              children: [
                const Text(
                  'Lumis',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(width: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: LumisTheme.surfaceHigh,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: LumisTheme.border),
                  ),
                  child: Text(
                    widget.controller.haReachable ? 'LAN + HA' : 'LAN-only',
                    style: const TextStyle(
                      fontSize: 11,
                      color: LumisTheme.textMuted,
                    ),
                  ),
                ),
              ],
            ),
            actions: _index == 0 && widget.controller.isLoaded
                ? [
                    IconButton(
                      tooltip: 'Scan LAN',
                      icon: const Icon(Icons.wifi_find),
                      onPressed: () => showScanLanDialog(
                        context,
                        controller: widget.controller,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Add device',
                      icon: const Icon(Icons.add),
                      onPressed: () => showDeviceEditorDialog(
                        context,
                        controller: widget.controller,
                      ),
                    ),
                    const SizedBox(width: 8),
                  ]
                : null,
          ),
          body: widget.controller.isLoaded
              ? (wide
                  ? Row(
                      children: [
                        NavigationRail(
                          backgroundColor: LumisTheme.surface,
                          selectedIndex: _index,
                          onDestinationSelected: (i) {
                            if (i != _index) LumisHaptics.tick();
                            setState(() => _index = i);
                          },
                          labelType: NavigationRailLabelType.all,
                          destinations: const [
                            NavigationRailDestination(
                              icon: Icon(Icons.home_outlined),
                              selectedIcon: Icon(Icons.home),
                              label: Text('Rooms'),
                            ),
                            NavigationRailDestination(
                              icon: Icon(Icons.graphic_eq_outlined),
                              selectedIcon: Icon(Icons.graphic_eq),
                              label: Text('Effects'),
                            ),
                            NavigationRailDestination(
                              icon: Icon(Icons.tune_outlined),
                              selectedIcon: Icon(Icons.tune),
                              label: Text('System'),
                            ),
                          ],
                        ),
                        const VerticalDivider(width: 1),
                        Expanded(child: body),
                      ],
                    )
                  : body)
              : const Center(child: CircularProgressIndicator()),
          bottomNavigationBar: wide
              ? null
              : NavigationBar(
                  selectedIndex: _index,
                  onDestinationSelected: (i) {
                    if (i != _index) LumisHaptics.tick();
                    setState(() => _index = i);
                  },
                  destinations: const [
                    NavigationDestination(
                      icon: Icon(Icons.home_outlined),
                      selectedIcon: Icon(Icons.home),
                      label: 'Rooms',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.graphic_eq_outlined),
                      selectedIcon: Icon(Icons.graphic_eq),
                      label: 'Effects',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.tune_outlined),
                      selectedIcon: Icon(Icons.tune),
                      label: 'System',
                    ),
                  ],
                ),
        );
      },
    );
  }
}
