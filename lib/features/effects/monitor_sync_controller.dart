import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../core/drivers/ddp_packet.dart';
import '../../core/engine/monitor_sync_remote.dart';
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

  final File? configFile;
  final bool _enablePlatformChannels;

  final Map<String, ScreenSyncSampler> _samplers = {};
  final Map<String, Uint8List> _previewByDevice = {};
  final Map<String, int> _lastWizSendUs = {};
  final DdpFramer _framer = DdpFramer();
  final MonitorSyncRemoteClient _remoteClient = MonitorSyncRemoteClient();
  MonitorSyncRemoteServer? _remoteServer;

  RawDatagramSocket? _udpSocket;
  StreamSubscription<dynamic>? _frameSub;
  ScreenSyncConfig _config = const ScreenSyncConfig();
  bool _running = false;
  double _actualFps = 0;
  int _frameCount = 0;
  final Stopwatch _sw = Stopwatch();
  int _lastFpsUs = 0;
  String? _statusMessage;
  String? _localIp;
  MonitorSyncRemoteStatus? _remoteStatus;
  bool _remoteBusy = false;

  bool get isLinuxNative => Platform.isLinux;
  ScreenSyncConfig get config => _config;
  bool get running => _running;
  double get actualFps => _actualFps;
  String? get statusMessage => _statusMessage;
  String? get localIp => _localIp;
  int get remotePort => MonitorSyncRemoteServer.defaultPort;
  MonitorSyncRemoteStatus? get remoteStatus => _remoteStatus;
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
      );
      await _remoteServer!.start();
      notifyListeners();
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
    for (final s in _samplers.values) {
      s.reset();
    }
    notifyListeners();
    await _saveConfig();
  }

  // ---------------------------------------------------------------------------
  // Sync Zone Target CRUD
  // ---------------------------------------------------------------------------

  Future<void> addOrUpdateTarget(SyncZoneTarget target) async {
    final list = List<SyncZoneTarget>.from(_config.targets);
    final idx = list.indexWhere((t) => t.deviceId == target.deviceId);
    if (idx >= 0) {
      list[idx] = target;
    } else {
      list.add(target);
    }
    _samplers.remove(target.deviceId);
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
    _samplers.remove(deviceId);
    _previewByDevice.remove(deviceId);
    final list =
        _config.targets.where((t) => t.deviceId != deviceId).toList();
    await updateConfig(_config.copyWith(targets: list));
  }

  // ---------------------------------------------------------------------------
  // Native Linux Capture + Multi-Zone Dispatch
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
    _frameCount = 0;
    for (final s in _samplers.values) {
      s.reset();
    }
    if (!_sw.isRunning) _sw.start();
    _lastFpsUs = _sw.elapsedMicroseconds;
    notifyListeners();

    try {
      _udpSocket ??= await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      await _frameSub?.cancel();
      _frameSub = _eventChannel.receiveBroadcastStream().listen(
        (event) {
          if (event is Uint8List) {
            _handleRawFrame(event);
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

  void _handleRawFrame(Uint8List frame) {
    final nowUs = _sw.elapsedMicroseconds;
    for (final target in _config.targets) {
      if (!target.enabled) continue;
      final sampler = _samplers.putIfAbsent(
        target.deviceId,
        ScreenSyncSampler.new,
      );
      final rgb = sampler.processZone(
        frame,
        _config.sampleW,
        _config.sampleH,
        _config,
        target,
      );
      if (rgb.isEmpty) continue;
      _previewByDevice[target.deviceId] = rgb;

      final addr = InternetAddress.tryParse(target.host.trim());
      if (_udpSocket == null || addr == null) continue;

      if (target.protocol == LightProtocol.wled) {
        final payload = _config.rgbwDdp ? ScreenSyncSampler.packRgbw(rgb) : rgb;
        final packets = _framer.frameRgb(payload);
        for (final pkt in packets) {
          try {
            _udpSocket!.send(pkt.encode(), addr, target.port);
          } catch (_) {}
        }
      } else if (target.protocol == LightProtocol.wiz) {
        // Throttle WiZ UDP JSON updates to ~8 Hz so bulbs never drop packets.
        final lastUs = _lastWizSendUs[target.deviceId] ?? 0;
        if (nowUs - lastUs >= 125000) {
          _lastWizSendUs[target.deviceId] = nowUs;
          final pixels = rgb.length ~/ 3;
          var r = 0, g = 0, b = 0;
          for (var i = 0; i < pixels; i++) {
            r += rgb[i * 3];
            g += rgb[i * 3 + 1];
            b += rgb[i * 3 + 2];
          }
          if (pixels > 0) {
            r ~/= pixels;
            g ~/= pixels;
            b ~/= pixels;
          }
          final maxC = [r, g, b].reduce((a, c) => a > c ? a : c);
          final dimming = ((maxC / 255.0) * 90 + 10).round().clamp(10, 100);
          final payload = utf8.encode(
            jsonEncode({
              'method': 'setPilot',
              'params': {
                'state': maxC > 0,
                if (maxC > 0) 'dimming': dimming,
                if (maxC > 0) 'r': r,
                if (maxC > 0) 'g': g,
                if (maxC > 0) 'b': b,
              },
            }),
          );
          try {
            _udpSocket!.send(payload, addr, 38899);
          } catch (_) {}
        }
      }
    }

    _frameCount++;
    if (nowUs - _lastFpsUs >= 500000) {
      final elapsedUs = nowUs - _lastFpsUs;
      _actualFps = (_frameCount * 1e6) / (elapsedUs == 0 ? 1 : elapsedUs);
      _frameCount = 0;
      _lastFpsUs = nowUs;
      notifyListeners();
    }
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
    _udpSocket?.close();
    _udpSocket = null;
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

  Future<void> setRemoteHost(String host) async {
    _config = _config.copyWith(remoteHost: host.trim());
    notifyListeners();
    await _saveConfig();
  }

  Future<void> refreshRemoteStatus() async {
    final host = _config.remoteHost.trim();
    if (host.isEmpty) {
      _remoteStatus = null;
      _statusMessage = 'Enter your Linux desktop IP first.';
      notifyListeners();
      return;
    }
    _remoteBusy = true;
    _statusMessage = null;
    notifyListeners();
    final status = await _remoteClient.fetchStatus(host);
    _remoteBusy = false;
    _remoteStatus = status;
    if (status == null) {
      _statusMessage = 'Desktop unreachable at $host:$remotePort';
    }
    notifyListeners();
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
    _remoteBusy = false;
    _remoteStatus = status;
    if (status == null) {
      _statusMessage = 'Desktop unreachable at $host:$remotePort';
    }
    notifyListeners();
  }

  @override
  Future<void> dispose() async {
    await stop();
    await _remoteServer?.stop();
    super.dispose();
  }
}
