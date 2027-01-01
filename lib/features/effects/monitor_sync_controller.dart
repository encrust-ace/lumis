import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../core/engine/monitor_sync_remote.dart';
import '../../core/engine/monitor_sync_worker.dart';
import '../../core/engine/screen_sync_sampler.dart';
import '../../core/models/device.dart';

/// Owns native Linux Monitor Sync (Wayland ScreenCast Portal + PipeWire/GStreamer
/// + multi-zone sampler + WLED DDP / throttled WiZ UDP senders + LAN remote
/// HTTP server) AND Android remote control client targeting the desktop PC.
class MonitorSyncController extends ChangeNotifier {
  MonitorSyncController({
    this.configFile,
    this._enablePlatformChannels = true,
  });

  static const _methodChannel = MethodChannel('uk.encrustace.lumis/screen_sync');
  static const _eventChannel =
      EventChannel('uk.encrustace.lumis/screen_sync_frames');
  static const _storageChannel = MethodChannel('uk.encrustace.lumis/storage');

  final File? configFile;
  final bool _enablePlatformChannels;

  final Map<String, Uint8List> _previewByDevice = {};
  final MonitorSyncRemoteClient _remoteClient = MonitorSyncRemoteClient();
  MonitorSyncRemoteServer? _remoteServer;

  Isolate? _workerIsolate;
  ReceivePort? _workerReplyPort;
  SendPort? _workerSendPort;
  StreamSubscription<dynamic>? _frameSub;
  ScreenSyncConfig _config = const ScreenSyncConfig();
  bool _running = false;
  double _actualFps = 0;
  String? _statusMessage;
  String? _localIp;
  MonitorSyncRemoteStatus? _remoteStatus;
  ScreenSyncConfig? _remoteConfig;
  StreamSubscription<Map<String, dynamic>>? _remoteEventSub;
  String? _remoteEventHost;
  bool _remoteBusy = false;
  Timer? _remoteConfigDebounce;

  bool get isLinuxNative => Platform.isLinux;
  ScreenSyncConfig get config => _config;
  bool get running => _running;
  double get actualFps => _actualFps;
  String? get statusMessage => _statusMessage;
  String? get localIp => _localIp;
  int get remotePort => MonitorSyncRemoteServer.defaultPort;
  MonitorSyncRemoteStatus? get remoteStatus => _remoteStatus;
  ScreenSyncConfig? get remoteConfig => _remoteConfig;
  bool get isRemoteOnline => _remoteStatus != null;
  bool get remoteBusy => _remoteBusy;

  List<SyncZoneTarget> get enabledTargets =>
      _config.targets.where((t) => t.enabled).toList(growable: false);

  int get totalEnabledLeds => enabledTargets.fold(
        0,
        (sum, t) =>
            sum +
            (t.role == SyncZoneRole.perimeter
                ? _config.layout.totalLeds
                : t.ledCount),
      );

  Uint8List? previewFor(String deviceId) => _previewByDevice[deviceId];

  /// Legacy convenience getter returning the perimeter preview bytes (if any).
  Uint8List get previewLeds {
    for (final t in _config.targets) {
      if (t.role == SyncZoneRole.perimeter && _previewByDevice.containsKey(t.deviceId)) {
        return _previewByDevice[t.deviceId]!;
      }
    }
    return Uint8List(0);
  }

  Future<void> init() async {
    await _loadConfig();
    if (_enablePlatformChannels && Platform.isLinux) {
      _localIp = await MonitorSyncRemoteServer.localIp();
      _remoteServer = MonitorSyncRemoteServer(
        statusProvider: () => MonitorSyncRemoteStatus(
          running: _running,
          fps: _actualFps,
          targetIp: enabledTargets.isNotEmpty
              ? enabledTargets.first.host
              : _config.wledIp,
          leds: totalEnabledLeds,
          hostname: Platform.localHostname,
        ),
        onStart: start,
        onStop: stop,
        configProvider: () => _config.toJson(),
        onUpdateConfig: (json) async {
          final incoming = ScreenSyncConfig.fromJson(json)
              .copyWith(remoteHost: _config.remoteHost);
          await updateConfig(incoming);
          return _config.toJson();
        },
        onShowWindow: () async {
          try {
            await _storageChannel.invokeMethod('showWindow');
          } catch (_) {}
        },
        onQuit: () async {
          await stop();
          try {
            await _storageChannel.invokeMethod('quitApp');
          } catch (_) {}
        },
      );
      await _remoteServer!.start();
      unawaited(MonitorSyncRemoteServer.broadcastOnlineBeacon());
      notifyListeners();
    } else if (_enablePlatformChannels &&
        _config.remoteHost.trim().isNotEmpty) {
      // Silently probe desktop PC on launch so Android shows remote config
      // automatically whenever the desktop app is active.
      unawaited(refreshRemoteStatus(silent: true));
    }
  }

  Future<void> _loadConfig() async {
    final file = configFile;
    if (file == null || !await file.exists()) return;
    try {
      final raw = await file.readAsString();
      final json = jsonDecode(raw);
      if (json is Map<String, dynamic>) {
        _config = ScreenSyncConfig.fromJson(json);
      }
    } catch (_) {
      // Keep defaults on unreadable config.
    }
  }

  Future<void> _saveConfig() async {
    final file = configFile;
    if (file == null) return;
    try {
      await file.parent.create(recursive: true);
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(
        const JsonEncoder.withIndent('  ').convert(_config.toJson()),
        flush: true,
      );
      await tmp.rename(file.path);
    } catch (_) {}
  }

  Future<void> updateConfig(ScreenSyncConfig next) async {
    _config = next;
    _workerSendPort?.send(MonitorSyncConfigCmd(_config.toJson()));
    _remoteServer?.broadcastState();
    notifyListeners();
    await _saveConfig();
  }

  // ---------------------------------------------------------------------------
  // Sync Zone Target CRUD
  // ---------------------------------------------------------------------------

  /// Keeps Monitor Sync target hosts, names, ports, and LED counts in sync
  /// with the single source of truth in System → Devices.
  void syncFromDevices(List<LightDevice> devices) {
    if (_config.targets.isEmpty || devices.isEmpty) return;
    final byId = {for (final d in devices) d.id: d};
    var changed = false;
    final updated = _config.targets.map((t) {
      final d = byId[t.deviceId];
      if (d == null) return t;
      final nextLeds =
          d.capabilities.supportsDdp ? d.capabilities.pixelCount : t.ledCount;
      final nextPort = d.ddpPort;
      final nextUni = d.capabilities.e131Universe;
      if (d.host == t.host &&
          d.name == t.name &&
          nextLeds == t.ledCount &&
          nextPort == t.port &&
          nextUni == t.e131Universe) {
        return t;
      }
      changed = true;
      return t.copyWith(
        host: d.host,
        name: d.name,
        ledCount: nextLeds,
        port: nextPort,
        e131Universe: nextUni,
      );
    }).toList(growable: false);
    if (!changed) return;
    final firstWled = updated.where((t) => t.protocol == LightProtocol.wled);
    unawaited(
      updateConfig(
        _config.copyWith(
          targets: updated,
          wledIp: firstWled.isNotEmpty ? firstWled.first.host : _config.wledIp,
        ),
      ),
    );
  }

  Future<void> addOrUpdateTarget(SyncZoneTarget target) async {
    final list = List<SyncZoneTarget>.from(_config.targets);
    final idx = list.indexWhere((t) => t.deviceId == target.deviceId);
    if (idx >= 0) {
      list[idx] = target;
    } else {
      list.add(target);
    }
    final firstWled = list.where((t) => t.protocol == LightProtocol.wled);
    await updateConfig(
      _config.copyWith(
        targets: list,
        wledIp: firstWled.isNotEmpty ? firstWled.first.host : _config.wledIp,
      ),
    );
  }

  Future<void> toggleTarget(String deviceId, bool enabled) async {
    final list = _config.targets
        .map((t) => t.deviceId == deviceId ? t.copyWith(enabled: enabled) : t)
        .toList(growable: false);
    if (!enabled) {
      _previewByDevice.remove(deviceId);
      final target = _config.targets.where((t) => t.deviceId == deviceId);
      if (target.isNotEmpty &&
          target.first.protocol == LightProtocol.wled &&
          _config.releaseOnExit) {
        unawaited(_releaseWledLive(target.first.host));
      }
    }
    await updateConfig(_config.copyWith(targets: list));
  }

  Future<void> removeTarget(String deviceId) async {
    final existing = _config.targets.where((t) => t.deviceId == deviceId);
    if (existing.isNotEmpty &&
        existing.first.protocol == LightProtocol.wled &&
        _running &&
        _config.releaseOnExit) {
      unawaited(_releaseWledLive(existing.first.host));
    }
    _previewByDevice.remove(deviceId);
    final list =
        _config.targets.where((t) => t.deviceId != deviceId).toList();
    await updateConfig(_config.copyWith(targets: list));
  }

  // ---------------------------------------------------------------------------
  // Native Linux Capture + Multi-Zone Dispatch (Worker Isolate)
  // ---------------------------------------------------------------------------

  Future<void> start() async {
    if (!Platform.isLinux || !_enablePlatformChannels) return;
    if (enabledTargets.isEmpty) {
      _statusMessage = 'Add and enable at least one synced light first.';
      notifyListeners();
      return;
    }

    _statusMessage = null;
    _running = true;
    _remoteServer?.broadcastState();
    notifyListeners();

    try {
      await _spawnWorker();
      await _frameSub?.cancel();
      _frameSub = _eventChannel.receiveBroadcastStream().listen(
        (event) {
          if (event is Uint8List) {
            final port = _workerSendPort;
            if (port != null) {
              port.send(
                MonitorSyncFrameCmd(TransferableTypedData.fromList([event])),
              );
            }
          }
        },
        onError: (Object err) {
          _statusMessage = err.toString();
          unawaited(stop());
        },
      );
      await _methodChannel.invokeMethod<bool>('startCapture', {
        'width': _config.sampleW,
        'height': _config.sampleH,
        'fps': _config.fps,
      });
    } catch (e) {
      _statusMessage = 'Screen capture failed: $e';
      await stop();
    }
  }

  Future<void> _spawnWorker() async {
    await _stopWorker();
    final replyPort = ReceivePort();
    _workerReplyPort = replyPort;
    final ready = Completer<SendPort>();

    replyPort.listen((msg) {
      if (msg is SendPort && !ready.isCompleted) {
        ready.complete(msg);
      } else if (msg is MonitorSyncWorkerStats && _running) {
        _actualFps = msg.fps;
        _previewByDevice
          ..clear()
          ..addAll(msg.previews);
        notifyListeners();
      }
    });

    _workerIsolate = await Isolate.spawn(
      monitorSyncWorkerEntry,
      replyPort.sendPort,
      debugName: 'lumis-monitor-sync',
    );
    _workerSendPort = await ready.future.timeout(const Duration(seconds: 3));
    _workerSendPort!.send(MonitorSyncConfigCmd(_config.toJson()));
  }

  Future<void> _stopWorker() async {
    _workerSendPort?.send(MonitorSyncStopCmd());
    _workerSendPort = null;
    _workerIsolate?.kill(priority: Isolate.immediate);
    _workerIsolate = null;
    _workerReplyPort?.close();
    _workerReplyPort = null;
  }

  Future<void> stop() async {
    _running = false;
    _actualFps = 0;
    await _frameSub?.cancel();
    _frameSub = null;
    if (Platform.isLinux && _enablePlatformChannels) {
      try {
        await _methodChannel.invokeMethod<bool>('stopCapture');
      } catch (_) {}
    }
    await _stopWorker();
    _remoteServer?.broadcastState();
    if (_config.releaseOnExit) {
      final released = <String>{};
      for (final t in _config.targets) {
        if (t.protocol == LightProtocol.wled &&
            t.host.trim().isNotEmpty &&
            released.add(t.host.trim())) {
          unawaited(_releaseWledLive(t.host.trim()));
        }
      }
    }
    notifyListeners();
  }

  Future<void> _releaseWledLive(String ip) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(milliseconds: 1200);
    try {
      final uri = Uri(scheme: 'http', host: ip, port: 80, path: '/json/state');
      final req = await client.postUrl(uri);
      req.persistentConnection = false;
      req.headers.contentType = ContentType.json;
      final body = utf8.encode('{"live":false}');
      req.contentLength = body.length;
      req.add(body);
      final res = await req.close();
      await res.drain<void>();
    } catch (_) {
    } finally {
      client.close(force: true);
    }
  }

  // ---------------------------------------------------------------------------
  // Android Remote Toggle Client
  // ---------------------------------------------------------------------------

  void _connectRemoteEvents(String host) {
    if (_remoteEventHost == host && _remoteEventSub != null) return;
    _disconnectRemoteEvents();
    _remoteEventHost = host;
    _remoteEventSub = _remoteClient.watchEvents(host).listen(
      (event) {
        final s = event['status'];
        if (s is Map<String, dynamic>) {
          _remoteStatus = MonitorSyncRemoteStatus.fromJson(s);
        }
        final c = event['config'];
        if (c is Map<String, dynamic>) {
          _remoteConfig = ScreenSyncConfig.fromJson(c);
        }
        _statusMessage = null;
        notifyListeners();
      },
      onDone: () {
        _remoteEventSub = null;
        _remoteEventHost = null;
        if (_remoteStatus != null || _remoteConfig != null) {
          _remoteStatus = null;
          _remoteConfig = null;
          notifyListeners();
        }
      },
    );
  }

  void _disconnectRemoteEvents() {
    unawaited(_remoteEventSub?.cancel());
    _remoteEventSub = null;
    _remoteEventHost = null;
  }

  Future<void> setRemoteHost(String host) async {
    _disconnectRemoteEvents();
    _config = _config.copyWith(remoteHost: host.trim());
    _remoteStatus = null;
    _remoteConfig = null;
    notifyListeners();
    await _saveConfig();
  }

  Future<void> refreshRemoteStatus({bool silent = false}) async {
    final host = _config.remoteHost.trim();
    if (host.isEmpty) {
      _disconnectRemoteEvents();
      _remoteStatus = null;
      _remoteConfig = null;
      if (!silent) {
        _statusMessage = 'Enter your Linux desktop IP first.';
      }
      notifyListeners();
      return;
    }
    if (!silent) {
      _remoteBusy = true;
      _statusMessage = null;
      notifyListeners();
    }
    final status = await _remoteClient.fetchStatus(host);
    Map<String, dynamic>? cfgJson;
    if (status != null) {
      cfgJson = await _remoteClient.fetchConfig(host);
    }
    _remoteBusy = false;
    _remoteStatus = status;
    _remoteConfig =
        cfgJson != null ? ScreenSyncConfig.fromJson(cfgJson) : null;
    if (status != null) {
      _statusMessage = null;
      _connectRemoteEvents(host);
    } else {
      _disconnectRemoteEvents();
      if (!silent) {
        _statusMessage = 'Desktop unreachable at $host:$remotePort';
      }
    }
    notifyListeners();
  }

  Future<void> updateRemoteConfig(
    ScreenSyncConfig next, {
    bool debounce = false,
  }) async {
    final host = _config.remoteHost.trim();
    if (host.isEmpty) return;
    _remoteConfig = next;
    notifyListeners();

    Future<void> push() async {
      final res = await _remoteClient.updateConfig(host, next.toJson());
      if (res == null) {
        _statusMessage = 'Failed to sync config to $host:$remotePort';
        notifyListeners();
      } else {
        _statusMessage = null;
      }
    }

    _remoteConfigDebounce?.cancel();
    if (debounce) {
      _remoteConfigDebounce = Timer(const Duration(milliseconds: 120), () {
        unawaited(push());
      });
    } else {
      await push();
    }
  }

  Future<void> addOrUpdateRemoteTarget(SyncZoneTarget target) async {
    final current = _remoteConfig;
    if (current == null) return;
    final list = List<SyncZoneTarget>.from(current.targets);
    final idx = list.indexWhere((t) => t.deviceId == target.deviceId);
    if (idx >= 0) {
      list[idx] = target;
    } else {
      list.add(target);
    }
    final firstWled = list.where((t) => t.protocol == LightProtocol.wled);
    await updateRemoteConfig(
      current.copyWith(
        targets: list,
        wledIp: firstWled.isNotEmpty ? firstWled.first.host : current.wledIp,
      ),
    );
  }

  Future<void> toggleRemoteTarget(String deviceId, bool enabled) async {
    final current = _remoteConfig;
    if (current == null) return;
    final list = current.targets
        .map((t) => t.deviceId == deviceId ? t.copyWith(enabled: enabled) : t)
        .toList(growable: false);
    await updateRemoteConfig(current.copyWith(targets: list));
  }

  Future<void> removeRemoteTarget(String deviceId) async {
    final current = _remoteConfig;
    if (current == null) return;
    final list = current.targets
        .where((t) => t.deviceId != deviceId)
        .toList(growable: false);
    await updateRemoteConfig(current.copyWith(targets: list));
  }

  Future<void> toggleRemoteSync(bool enable) async {
    final host = _config.remoteHost.trim();
    if (host.isEmpty) {
      _statusMessage = 'Enter your Linux desktop IP first.';
      notifyListeners();
      return;
    }
    _remoteBusy = true;
    _statusMessage = null;
    notifyListeners();
    final status = enable
        ? await _remoteClient.startSync(host)
        : await _remoteClient.stopSync(host);
    Map<String, dynamic>? cfgJson;
    if (status != null && _remoteConfig == null) {
      cfgJson = await _remoteClient.fetchConfig(host);
    }
    _remoteBusy = false;
    _remoteStatus = status;
    if (cfgJson != null) {
      _remoteConfig = ScreenSyncConfig.fromJson(cfgJson);
    }
    if (status == null) {
      _disconnectRemoteEvents();
      _remoteConfig = null;
      _statusMessage = 'Desktop unreachable at $host:$remotePort';
    } else {
      _connectRemoteEvents(host);
    }
    notifyListeners();
  }

  @override
  Future<void> dispose() async {
    _disconnectRemoteEvents();
    _remoteConfigDebounce?.cancel();
    await stop();
    await _remoteServer?.stop();
    super.dispose();
  }
}
