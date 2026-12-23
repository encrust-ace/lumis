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
/// + edge sampler + DDP sender + LAN remote HTTP server) AND Android remote
/// control client targeting the desktop PC on the same LAN.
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

  final ScreenSyncSampler _sampler = ScreenSyncSampler();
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
  Uint8List _previewLeds = Uint8List(0);
  String? _statusMessage;
  String? _localIp;
  MonitorSyncRemoteStatus? _remoteStatus;
  bool _remoteBusy = false;

  bool get isLinuxNative => Platform.isLinux;
  ScreenSyncConfig get config => _config;
  bool get running => _running;
  double get actualFps => _actualFps;
  Uint8List get previewLeds => _previewLeds;
  String? get statusMessage => _statusMessage;
  String? get localIp => _localIp;
  int get remotePort => MonitorSyncRemoteServer.defaultPort;
  MonitorSyncRemoteStatus? get remoteStatus => _remoteStatus;
  bool get remoteBusy => _remoteBusy;

  Future<void> init() async {
    await _loadConfig();
    if (_enablePlatformChannels && Platform.isLinux) {
      _localIp = await MonitorSyncRemoteServer.localIp();
      _remoteServer = MonitorSyncRemoteServer(
        statusProvider: () => MonitorSyncRemoteStatus(
          running: _running,
          fps: _actualFps,
          targetIp: _config.wledIp,
          leds: _config.layout.totalLeds,
          hostname: Platform.localHostname,
        ),
        onStart: () async {
          await start();
        },
        onStop: () async {
          await stop();
        },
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
    _sampler.reset();
    notifyListeners();
    await _saveConfig();
  }

  void bindTargetDevice(LightDevice device) {
    unawaited(
      updateConfig(
        _config.copyWith(
          targetDeviceId: device.id,
          wledIp: device.host,
          ddpPort: device.ddpPort,
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Native Linux Capture + DDP streaming
  // ---------------------------------------------------------------------------

  Future<void> start() async {
    if (!Platform.isLinux || !_enablePlatformChannels) return;
    if (_config.wledIp.trim().isEmpty) {
      _statusMessage = 'Select a WLED target strip first.';
      notifyListeners();
      return;
    }

    _statusMessage = null;
    _running = true;
    _frameCount = 0;
    _sampler.reset();
    if (!_sw.isRunning) _sw.start();
    _lastFpsUs = _sw.elapsedMicroseconds;
    notifyListeners();

    try {
      _udpSocket ??= await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      _frameSub?.cancel();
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
    final rgb = _sampler.processFrame(
      frame,
      _config.sampleW,
      _config.sampleH,
      _config,
    );
    if (rgb.isEmpty) return;
    _previewLeds = rgb;

    final addr = InternetAddress.tryParse(_config.wledIp.trim());
    if (_udpSocket != null && addr != null) {
      final payload = _config.rgbwDdp ? ScreenSyncSampler.packRgbw(rgb) : rgb;
      final packets = _framer.frameRgb(payload);
      for (final pkt in packets) {
        try {
          _udpSocket!.send(pkt.encode(), addr, _config.ddpPort);
        } catch (_) {}
      }
    }

    _frameCount++;
    final nowUs = _sw.elapsedMicroseconds;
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
    if (_config.releaseOnExit && _config.wledIp.trim().isNotEmpty) {
      unawaited(_releaseWledLive(_config.wledIp.trim()));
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
