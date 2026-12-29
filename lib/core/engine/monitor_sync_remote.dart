import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Lightweight local LAN HTTP API so your Android phone can remotely start/stop
/// and inspect Monitor Sync on your Linux desktop (port `41880`).
class MonitorSyncRemoteStatus {
  const MonitorSyncRemoteStatus({
    required this.running,
    required this.fps,
    required this.targetIp,
    required this.leds,
    required this.hostname,
  });

  final bool running;
  final double fps;
  final String targetIp;
  final int leds;
  final String hostname;

  Map<String, dynamic> toJson() => {
        'running': running,
        'fps': fps,
        'targetIp': targetIp,
        'leds': leds,
        'hostname': hostname,
      };

  factory MonitorSyncRemoteStatus.fromJson(Map<String, dynamic> json) =>
      MonitorSyncRemoteStatus(
        running: json['running'] as bool? ?? false,
        fps: (json['fps'] as num?)?.toDouble() ?? 0.0,
        targetIp: json['targetIp'] as String? ?? '',
        leds: (json['leds'] as num?)?.toInt() ?? 0,
        hostname: json['hostname'] as String? ?? 'desktop',
      );
}

/// Embedded LAN HTTP server hosted by Lumis on Linux desktop.
class MonitorSyncRemoteServer {
  MonitorSyncRemoteServer({
    required this.statusProvider,
    required this.onStart,
    required this.onStop,
    this.configProvider,
    this.onUpdateConfig,
    this.onShowWindow,
    this.onQuit,
    this.port = defaultPort,
  });

  static const int defaultPort = 41880;
  static const int discoveryBeaconPort = 41882;

  /// Sends a single lightweight UDP broadcast so Android phones detect
  /// the desktop coming online instantaneously with zero polling.
  static Future<void> broadcastOnlineBeacon() async {
    RawDatagramSocket? sock;
    try {
      sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      sock.broadcastEnabled = true;
      final ip = await localIp() ?? '';
      final payload = utf8.encode(
        jsonEncode({
          'type': 'lumis_online',
          'hostname': Platform.localHostname,
          'ip': ip,
          'port': defaultPort,
        }),
      );
      sock.send(
        payload,
        InternetAddress('255.255.255.255'),
        discoveryBeaconPort,
      );
    } catch (_) {
    } finally {
      sock?.close();
    }
  }

  final MonitorSyncRemoteStatus Function() statusProvider;
  final Future<void> Function() onStart;
  final Future<void> Function() onStop;
  final Map<String, dynamic> Function()? configProvider;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic> configJson)?
      onUpdateConfig;
  final Future<void> Function()? onShowWindow;
  final Future<void> Function()? onQuit;
  final int port;

  HttpServer? _server;
  final Set<HttpResponse> _eventClients = {};

  bool get isRunning => _server != null;

  /// Pushes the latest status + config snapshot to all connected SSE clients.
  void broadcastState() {
    if (_eventClients.isEmpty) return;
    final payload = jsonEncode({
      'status': statusProvider().toJson(),
      if (configProvider != null) 'config': configProvider!(),
    });
    final chunk = 'data: $payload\n\n';
    for (final client in List<HttpResponse>.from(_eventClients)) {
      try {
        client.write(chunk);
        unawaited(client.flush().catchError((_) {}));
      } catch (_) {
        _eventClients.remove(client);
      }
    }
  }

  Future<void> start() async {
    if (_server != null) return;
    try {
      _server = await HttpServer.bind(InternetAddress.anyIPv4, port);
      unawaited(_serve(_server!));
    } catch (_) {
      _server = null;
    }
  }

  Future<void> _serve(HttpServer server) async {
    await for (final req in server) {
      final res = req.response;
      final path = req.uri.path;
      if (req.method == 'GET' && path == '/api/monitor-sync/events') {
        res.statusCode = HttpStatus.ok;
        res.headers.set(HttpHeaders.contentTypeHeader, 'text/event-stream');
        res.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
        res.headers.set(HttpHeaders.connectionHeader, 'keep-alive');
        res.bufferOutput = false;
        _eventClients.add(res);
        final initial = jsonEncode({
          'status': statusProvider().toJson(),
          if (configProvider != null) 'config': configProvider!(),
        });
        try {
          res.write('data: $initial\n\n');
          unawaited(res.flush().catchError((_) {}));
        } catch (_) {
          _eventClients.remove(res);
          continue;
        }
        unawaited(
          res.done
              .whenComplete(() => _eventClients.remove(res))
              .catchError((_) => _eventClients.remove(res)),
        );
        continue;
      }

      res.headers.contentType = ContentType.json;
      try {
        if (req.method == 'GET' && path == '/api/monitor-sync/status') {
          res.statusCode = HttpStatus.ok;
          res.write(jsonEncode(statusProvider().toJson()));
        } else if (req.method == 'POST' && path == '/api/monitor-sync/start') {
          await onStart();
          res.statusCode = HttpStatus.ok;
          res.write(jsonEncode(statusProvider().toJson()));
        } else if (req.method == 'POST' && path == '/api/monitor-sync/stop') {
          await onStop();
          res.statusCode = HttpStatus.ok;
          res.write(jsonEncode(statusProvider().toJson()));
        } else if (req.method == 'GET' && path == '/api/monitor-sync/config') {
          if (configProvider == null) {
            res.statusCode = HttpStatus.notImplemented;
            res.write(jsonEncode({'error': 'config not supported'}));
          } else if (req.method == 'POST' && path == '/api/monitor-sync/show') {
          await onShowWindow?.call();
          res.statusCode = HttpStatus.ok;
          res.write(jsonEncode({'ok': true}));
        } else if (req.method == 'POST' && path == '/api/monitor-sync/quit') {
          res.statusCode = HttpStatus.ok;
          res.write(jsonEncode({'ok': true}));
          unawaited(res.flush().then((_) => onQuit?.call()));
        } else {
            res.statusCode = HttpStatus.ok;
            res.write(jsonEncode(configProvider!()));
          }
        } else if (req.method == 'POST' && path == '/api/monitor-sync/config') {
          if (onUpdateConfig == null) {
            res.statusCode = HttpStatus.notImplemented;
            res.write(jsonEncode({'error': 'config update not supported'}));
          } else if (req.method == 'POST' && path == '/api/monitor-sync/show') {
          await onShowWindow?.call();
          res.statusCode = HttpStatus.ok;
          res.write(jsonEncode({'ok': true}));
        } else if (req.method == 'POST' && path == '/api/monitor-sync/quit') {
          res.statusCode = HttpStatus.ok;
          res.write(jsonEncode({'ok': true}));
          unawaited(res.flush().then((_) => onQuit?.call()));
        } else {
            final raw = await utf8.decoder.bind(req).join();
            final decoded = jsonDecode(raw);
            if (decoded is! Map<String, dynamic>) {
              res.statusCode = HttpStatus.badRequest;
              res.write(jsonEncode({'error': 'expected JSON object'}));
            } else if (req.method == 'POST' && path == '/api/monitor-sync/show') {
          await onShowWindow?.call();
          res.statusCode = HttpStatus.ok;
          res.write(jsonEncode({'ok': true}));
        } else if (req.method == 'POST' && path == '/api/monitor-sync/quit') {
          res.statusCode = HttpStatus.ok;
          res.write(jsonEncode({'ok': true}));
          unawaited(res.flush().then((_) => onQuit?.call()));
        } else {
              final updated = await onUpdateConfig!(decoded);
              res.statusCode = HttpStatus.ok;
              res.write(jsonEncode(updated));
            }
          }
        } else if (req.method == 'POST' && path == '/api/monitor-sync/show') {
          await onShowWindow?.call();
          res.statusCode = HttpStatus.ok;
          res.write(jsonEncode({'ok': true}));
        } else if (req.method == 'POST' && path == '/api/monitor-sync/quit') {
          res.statusCode = HttpStatus.ok;
          res.write(jsonEncode({'ok': true}));
          unawaited(res.flush().then((_) => onQuit?.call()));
        } else {
          res.statusCode = HttpStatus.notFound;
          res.write(jsonEncode({'error': 'not found'}));
        }
      } catch (e) {
        res.statusCode = HttpStatus.internalServerError;
        res.write(jsonEncode({'error': e.toString()}));
      } finally {
        await res.close();
      }
    }
  }

  Future<void> stop() async {
    for (final client in List<HttpResponse>.from(_eventClients)) {
      try {
        unawaited(client.close().catchError((_) {}));
      } catch (_) {}
    }
    _eventClients.clear();
    await _server?.close(force: true);
    _server = null;
  }

  /// Returns the first non-loopback local IPv4 address for display.
  static Future<String?> localIp() async {
    try {
      final ifaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      String? fallbackIp;
      for (final iface in ifaces) {
        final name = iface.name.toLowerCase();
        final isVirtual = name.startsWith('docker') ||
            name.startsWith('br-') ||
            name.startsWith('veth') ||
            name.startsWith('virbr') ||
            name.startsWith('tun') ||
            name.startsWith('tap') ||
            name.startsWith('wg') ||
            name.startsWith('tailscale');
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (!ip.startsWith('127.') && !ip.startsWith('169.254.')) {
            if (!isVirtual) return ip;
            fallbackIp ??= ip;
          }
        }
      }
      if (fallbackIp != null) return fallbackIp;
    } catch (_) {}
    return null;
  }
}

/// Client used by Android (or another LAN device) to toggle desktop Monitor Sync.
class MonitorSyncRemoteClient {
  MonitorSyncRemoteClient({this.port = MonitorSyncRemoteServer.defaultPort});

  final int port;

  Future<MonitorSyncRemoteStatus?> fetchStatus(
    String host, {
    Duration timeout = const Duration(milliseconds: 1200),
  }) async {
    final json =
        await _requestJson(host, 'GET', '/api/monitor-sync/status', timeout);
    return json == null ? null : MonitorSyncRemoteStatus.fromJson(json);
  }

  Future<MonitorSyncRemoteStatus?> startSync(
    String host, {
    Duration timeout = const Duration(milliseconds: 2000),
  }) async {
    final json =
        await _requestJson(host, 'POST', '/api/monitor-sync/start', timeout);
    return json == null ? null : MonitorSyncRemoteStatus.fromJson(json);
  }

  Future<MonitorSyncRemoteStatus?> stopSync(
    String host, {
    Duration timeout = const Duration(milliseconds: 2000),
  }) async {
    final json =
        await _requestJson(host, 'POST', '/api/monitor-sync/stop', timeout);
    return json == null ? null : MonitorSyncRemoteStatus.fromJson(json);
  }

  Future<Map<String, dynamic>?> fetchConfig(
    String host, {
    Duration timeout = const Duration(milliseconds: 1500),
  }) =>
      _requestJson(host, 'GET', '/api/monitor-sync/config', timeout);

  Future<Map<String, dynamic>?> updateConfig(
    String host,
    Map<String, dynamic> configJson, {
    Duration timeout = const Duration(milliseconds: 2000),
  }) =>
      _requestJson(
        host,
        'POST',
        '/api/monitor-sync/config',
        timeout,
        body: configJson,
      );

  /// Subscribes to live desktop status + config updates over SSE.
  Stream<Map<String, dynamic>> watchEvents(String host) {
    final trimmed = host.trim();
    late final StreamController<Map<String, dynamic>> controller;
    HttpClient? client;
    StreamSubscription<String>? lineSub;

    controller = StreamController<Map<String, dynamic>>(
      onListen: () async {
        if (trimmed.isEmpty) {
          await controller.close();
          return;
        }
        client = HttpClient()
          ..connectionTimeout = const Duration(milliseconds: 2000);
        try {
          final uri = Uri(
            scheme: 'http',
            host: trimmed,
            port: port,
            path: '/api/monitor-sync/events',
          );
          final req = await client!.getUrl(uri);
          req.headers.set(HttpHeaders.acceptHeader, 'text/event-stream');
          final res = await req.close();
          if (res.statusCode < 200 || res.statusCode >= 300) {
            await controller.close();
            return;
          }
          lineSub = res
              .transform(utf8.decoder)
              .transform(const LineSplitter())
              .listen(
            (line) {
              if (!line.startsWith('data:')) return;
              final raw = line.substring(5).trim();
              if (raw.isEmpty) return;
              try {
                final decoded = jsonDecode(raw);
                if (decoded is Map<String, dynamic> && !controller.isClosed) {
                  controller.add(decoded);
                }
              } catch (_) {}
            },
            onError: (_) {
              if (!controller.isClosed) unawaited(controller.close());
            },
            onDone: () {
              if (!controller.isClosed) unawaited(controller.close());
            },
          );
        } catch (_) {
          if (!controller.isClosed) unawaited(controller.close());
        }
      },
      onCancel: () async {
        await lineSub?.cancel();
        client?.close(force: true);
      },
    );
    return controller.stream;
  }

  Future<Map<String, dynamic>?> _requestJson(
    String host,
    String method,
    String path,
    Duration timeout, {
    Map<String, dynamic>? body,
  }) async {
    final trimmed = host.trim();
    if (trimmed.isEmpty) return null;
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final uri = Uri(scheme: 'http', host: trimmed, port: port, path: path);
      final req = await (method == 'POST'
              ? client.postUrl(uri)
              : client.getUrl(uri))
          .timeout(timeout);
      req.persistentConnection = false;
      if (body != null) {
        final bytes = utf8.encode(jsonEncode(body));
        req.headers.contentType = ContentType.json;
        req.contentLength = bytes.length;
        req.add(bytes);
      }
      final res = await req.close().timeout(timeout);
      final text = await res.transform(utf8.decoder).join().timeout(timeout);
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final json = jsonDecode(text);
      if (json is! Map<String, dynamic>) return null;
      return json;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
