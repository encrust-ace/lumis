import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/engine/monitor_sync_remote.dart';
import '../core/haptics/lumis_haptics.dart';
import '../features/diagnostics/diagnostics_screen.dart';
import '../features/effects/effects_screen.dart';
import '../features/effects/monitor_sync_controller.dart';
import '../features/lights/device_dialogs.dart';
import '../features/lights/lights_controller.dart';
import '../features/lights/lights_screen.dart';
import '../features/remote/remote_controller.dart';
import '../features/remote/remote_screen.dart';
import 'system_theme.dart';
import 'theme.dart';

class LumisApp extends StatelessWidget {
  const LumisApp({
    super.key,
    required this.controller,
    this.monitorSync,
    this.remote,
    this.systemTheme,
  });

  final RoomController controller;
  final MonitorSyncController? monitorSync;
  final RemoteController? remote;
  final SystemThemeController? systemTheme;

  @override
  Widget build(BuildContext context) {
    final themeCtrl = systemTheme;
    if (themeCtrl == null) {
      return MaterialApp(
        title: 'Lumis',
        debugShowCheckedModeBanner: false,
        theme: LumisTheme.light(),
        darkTheme: LumisTheme.dark(),
        themeMode: ThemeMode.system,
        home: _LumisShell(
          controller: controller,
          monitorSync: monitorSync,
          remote: remote,
        ),
      );
    }

    return ListenableBuilder(
      listenable: themeCtrl,
      builder: (context, _) => MaterialApp(
        title: 'Lumis',
        debugShowCheckedModeBanner: false,
        theme: LumisTheme.light(seed: themeCtrl.accent),
        darkTheme: LumisTheme.dark(seed: themeCtrl.accent),
        themeMode: themeCtrl.themeMode,
        home: _LumisShell(
          controller: controller,
          monitorSync: monitorSync,
          remote: remote,
        ),
      ),
    );
  }
}

class _LumisShell extends StatefulWidget {
  const _LumisShell({
    required this.controller,
    this.monitorSync,
    this.remote,
  });

  final RoomController controller;
  final MonitorSyncController? monitorSync;
  final RemoteController? remote;

  @override
  State<_LumisShell> createState() => _LumisShellState();
}

class _LumisShellState extends State<_LumisShell> with WidgetsBindingObserver {
  int _index = 0;
  RawDatagramSocket? _beaconSocket;
  bool? _lastNotifAudioStreaming;
  bool? _lastNotifScreenSync;
  bool? _lastNotifHasMedia;
  bool? _lastNotifPlaying;
  String? _lastNotifTitle;
  String? _lastNotifArtist;
  bool _hadRemoteSyncStatus = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.controller.engine.onStatusNotificationAction =
        _handleStatusNotificationAction;
    widget.controller.onLocalConfigChanged =
        widget.remote?.notifyLocalConfigChanged;
    widget.controller.onLocalDeviceStateChanged = (deviceId, state) {
      widget.remote?.notifyLocalDeviceStateChanged({
        'deviceId': deviceId,
        'isOn': state.isOn,
        'brightness': state.brightness,
        'color': state.color.toList(),
        'colorTempKelvin': state.colorTempKelvin,
      });
    };
    widget.remote?.onGetSharedConfig = widget.controller.exportSyncPayload;
    widget.remote?.onApplySharedConfig = widget.controller.applySyncPayload;
    widget.remote?.onRemoteDeviceStateReceived =
        widget.controller.applyRemoteDeviceState;
    widget.controller.addListener(_syncMonitorHosts);
    widget.controller.engine.telemetry.addListener(_syncStatusNotification);
    widget.monitorSync?.addListener(_syncVideoPriority);
    widget.monitorSync?.addListener(_syncStatusNotification);
    widget.remote?.addListener(_syncRemoteSse);
    widget.remote?.addListener(_syncStatusNotification);
    _syncMonitorHosts();
    _syncVideoPriority();
    _syncStatusNotification();
    if (!Platform.isLinux) {
      _startOnlineBeaconListener();
    }
  }

  @override
  void dispose() {
    _beaconSocket?.close();
    _beaconSocket = null;
    widget.controller.removeListener(_syncMonitorHosts);
    widget.controller.engine.telemetry.removeListener(_syncStatusNotification);
    widget.monitorSync?.removeListener(_syncVideoPriority);
    widget.monitorSync?.removeListener(_syncStatusNotification);
    widget.remote?.removeListener(_syncRemoteSse);
    widget.remote?.removeListener(_syncStatusNotification);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _syncMonitorHosts() {
    widget.monitorSync?.syncFromDevices(widget.controller.devices);
  }

  void _syncStatusNotification() {
    final audioStreaming = widget.controller.engine.telemetry.value.running;
    final screenSync = widget.monitorSync?.remoteStatus?.running ?? false;
    final remoteOnline = widget.remote?.isOnline ?? false;
    final hasMedia = remoteOnline && (widget.remote?.hasMedia ?? false);
    final isPlaying = hasMedia && (widget.remote?.isPlaying ?? false);
    final title = hasMedia ? (widget.remote?.mediaTitle ?? '') : '';
    final artist = hasMedia ? (widget.remote?.mediaArtist ?? '') : '';
    if (audioStreaming == _lastNotifAudioStreaming &&
        screenSync == _lastNotifScreenSync &&
        hasMedia == _lastNotifHasMedia &&
        isPlaying == _lastNotifPlaying &&
        title == _lastNotifTitle &&
        artist == _lastNotifArtist) {
      return;
    }
    _lastNotifAudioStreaming = audioStreaming;
    _lastNotifScreenSync = screenSync;
    _lastNotifHasMedia = hasMedia;
    _lastNotifPlaying = isPlaying;
    _lastNotifTitle = title;
    _lastNotifArtist = artist;
    widget.controller.engine.updateStatusNotification(
      audioStreaming: audioStreaming,
      screenSyncActive: screenSync,
      hasMedia: hasMedia,
      isPlaying: isPlaying,
      title: title,
      artist: artist,
    );
  }

  Future<void> _handleStatusNotificationAction(String action) async {
    switch (action) {
      case 'stop_screen_sync':
        await widget.monitorSync?.toggleRemoteSync(false);
      case 'media_prev':
      case 'media_play':
      case 'media_next':
        await widget.remote?.sendRemoteKey(action);
    }
  }

  Future<void> _startOnlineBeaconListener() async {
    try {
      final sock = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        MonitorSyncRemoteServer.discoveryBeaconPort,
        reuseAddress: true,
      );
      if (!mounted) {
        sock.close();
        return;
      }
      _beaconSocket = sock;
      sock.listen((event) {
        if (event != RawSocketEvent.read) return;
        final dg = sock.receive();
        if (dg == null) return;
        try {
          final json = jsonDecode(utf8.decode(dg.data));
          if (json is! Map<String, dynamic> ||
              json['type'] != 'lumis_online') {
            return;
          }
          final senderIp = dg.address.address;
          final remoteHost = widget.remote?.config.pairedHost.trim() ?? '';
          final syncHost = widget.monitorSync?.config.remoteHost.trim() ?? '';
          if ((remoteHost.isNotEmpty && remoteHost == senderIp) ||
              (syncHost.isNotEmpty && syncHost == senderIp)) {
            widget.remote?.checkConnection(silent: true);
            widget.monitorSync?.refreshRemoteStatus(silent: true);
          }
        } catch (_) {}
      });
    } catch (_) {}
  }

  void _syncRemoteSse() {
    final ms = widget.monitorSync;
    final remote = widget.remote;
    if (ms == null || remote == null || ms.isLinuxNative) return;
    if (ms.remoteStatus != null && remote.config.isPaired) {
      remote.ensureSseConnected();
    }
    if (remote.isOnline && ms.remoteStatus == null && !ms.remoteBusy) {
      final host = remote.config.pairedHost.trim();
      if (host.isNotEmpty) {
        if (ms.config.remoteHost.trim().isEmpty) {
          ms.setRemoteHost(host);
        }
        ms.refreshRemoteStatus(silent: true);
      }
    }
  }

  void _syncVideoPriority() {
    final ms = widget.monitorSync;
    if (ms == null) return;
    final Set<String> claimed;
    if (ms.isLinuxNative) {
      claimed = ms.running
          ? ms.enabledTargets.map((t) => t.deviceId).toSet()
          : const <String>{};
    } else {
      final remoteRunning = ms.remoteStatus?.running ?? false;
      final remoteCfg = ms.remoteConfig;
      claimed = (remoteRunning && remoteCfg != null)
          ? remoteCfg.targets
              .where((t) => t.enabled)
              .map((t) => t.deviceId)
              .toSet()
          : const <String>{};
      final hasSyncStatus = ms.remoteStatus != null;
      if (hasSyncStatus && (widget.remote?.config.isPaired ?? false)) {
        widget.remote?.ensureSseConnected();
      }
      if (!hasSyncStatus &&
          _hadRemoteSyncStatus &&
          (widget.remote?.isOnline ?? false)) {
        widget.remote?.markOffline();
      }
      _hadRemoteSyncStatus = hasSyncStatus;
    }
    widget.controller.setVideoSyncDeviceIds(claimed);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      widget.controller.engine.rebindUdpSocket();
      widget.controller.probeAllDevices();
      widget.remote?.checkConnection(silent: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final wide = MediaQuery.sizeOf(context).width >= 760;
        final hasRemote = widget.remote != null;
        final body = switch (_index) {
          0 => LightsScreen(controller: widget.controller),
          1 => EffectsScreen(
            controller: widget.controller,
            monitorSync: widget.monitorSync,
          ),
          2 when hasRemote => RemoteScreen(
            remote: widget.remote!,
            defaultHost: widget.monitorSync?.config.remoteHost ?? '',
          ),
          _ => DiagnosticsScreen(
            controller: widget.controller,
            monitorSync: widget.monitorSync,
          ),
        };
        final systemIndex = hasRemote ? 3 : 2;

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
                    color: scheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                  child: Text(
                    widget.controller.haReachable ? 'LAN + HA' : 'LAN-only',
                    style: TextStyle(
                      fontSize: 11,
                      color: scheme.onSurfaceVariant,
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
                          selectedIndex: _index,
                          onDestinationSelected: (i) {
                            if (i != _index) {
                              LumisHaptics.tick();
                              if (i == 0 || i == systemIndex) {
                                widget.controller.probeAllDevices();
                              } else if (hasRemote && i == 2) {
                                widget.remote?.checkConnection(silent: true);
                              }
                            }
                            setState(() => _index = i);
                          },
                          labelType: NavigationRailLabelType.all,
                          destinations: [
                            const NavigationRailDestination(
                              icon: Icon(Icons.lightbulb_outline),
                              selectedIcon: Icon(Icons.lightbulb),
                              label: Text('Lights'),
                            ),
                            const NavigationRailDestination(
                              icon: Icon(Icons.graphic_eq_outlined),
                              selectedIcon: Icon(Icons.graphic_eq),
                              label: Text('Effects'),
                            ),
                            if (hasRemote)
                              const NavigationRailDestination(
                                icon: Icon(Icons.phonelink_outlined),
                                selectedIcon: Icon(Icons.phonelink),
                                label: Text('Remote'),
                              ),
                            const NavigationRailDestination(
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
                    if (i != _index) {
                      LumisHaptics.tick();
                      if (i == 0 || i == systemIndex) {
                        widget.controller.probeAllDevices();
                      } else if (hasRemote && i == 2) {
                        widget.remote?.checkConnection(silent: true);
                      }
                    }
                    setState(() => _index = i);
                  },
                  destinations: [
                    const NavigationDestination(
                      icon: Icon(Icons.lightbulb_outline),
                      selectedIcon: Icon(Icons.lightbulb),
                      label: 'Lights',
                    ),
                    const NavigationDestination(
                      icon: Icon(Icons.graphic_eq_outlined),
                      selectedIcon: Icon(Icons.graphic_eq),
                      label: 'Effects',
                    ),
                    if (hasRemote)
                      const NavigationDestination(
                        icon: Icon(Icons.phonelink_outlined),
                        selectedIcon: Icon(Icons.phonelink),
                        label: 'Remote',
                      ),
                    const NavigationDestination(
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
