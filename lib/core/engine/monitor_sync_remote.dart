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
    this.port = defaultPort,
  });

  static const int defaultPort = 41880;

  final MonitorSyncRemoteStatus Function() statusProvider;
  final Future<void> Function() onStart;
  final Future<void> Function() onStop;
  final int port;

  HttpServer? _server;

  bool get isRunning => _server != null;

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
      res.headers.contentType = ContentType.json;
      try {
        final path = req.uri.path;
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
      for (final iface in ifaces) {
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (!ip.startsWith('127.') && !ip.startsWith('169.254.')) {
            return ip;
          }
        }
      }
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
  }) =>
      _request(host, 'GET', '/api/monitor-sync/status', timeout);

  Future<MonitorSyncRemoteStatus?> startSync(
    String host, {
    Duration timeout = const Duration(milliseconds: 2000),
  }) =>
      _request(host, 'POST', '/api/monitor-sync/start', timeout);

  Future<MonitorSyncRemoteStatus?> stopSync(
    String host, {
    Duration timeout = const Duration(milliseconds: 2000),
  }) =>
      _request(host, 'POST', '/api/monitor-sync/stop', timeout);

  Future<MonitorSyncRemoteStatus?> _request(
    String host,
    String method,
    String path,
    Duration timeout,
  ) async {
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
      final res = await req.close().timeout(timeout);
      final body = await res.transform(utf8.decoder).join().timeout(timeout);
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final json = jsonDecode(body);
      if (json is! Map<String, dynamic>) return null;
      return MonitorSyncRemoteStatus.fromJson(json);
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
