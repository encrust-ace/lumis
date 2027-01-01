import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/device.dart';

/// Progress snapshot emitted while scanning the local network.
class LanScanProgress {
  const LanScanProgress({
    required this.stage,
    required this.completed,
    required this.total,
    required this.found,
  });

  final String stage;
  final int completed;
  final int total;
  final List<LightDevice> found;

  double get fraction => total <= 0 ? 0.0 : (completed / total).clamp(0.0, 1.0);
}

/// Real local-network discovery scanner for WiZ (UDP broadcast :38899) and
/// WLED (HTTP `/json/info` across active IPv4 `/24` subnets).
///
/// Never blocks the UI thread; call [cancel] to abort early.
class LanScanner {
  LanScanner();

  bool _cancelled = false;

  void cancel() {
    _cancelled = true;
  }

  Future<List<LightDevice>> scan({
    List<LightDevice> existing = const [],
    Duration wizTimeout = const Duration(milliseconds: 1200),
    Duration wledHttpTimeout = const Duration(milliseconds: 650),
    int maxConcurrentHttp = 24,
    void Function(LanScanProgress progress)? onProgress,
  }) async {
    _cancelled = false;
    final discovered = <String, LightDevice>{};
    final existingKeys = _buildDedupKeys(existing);

    void addCandidate(LightDevice d) {
      final macKey = _normalizeMac(d.macAddress);
      if (existingKeys.contains('ip:${d.host}') ||
          (macKey != null && existingKeys.contains('mac:$macKey'))) {
        return;
      }
      final key = macKey != null ? 'mac:$macKey' : 'ip:${d.host}:${d.protocol.name}';
      discovered.putIfAbsent(key, () => d);
    }

    // 1. Determine active private IPv4 subnets (skip loopback / link-local).
    final localIps = await _localIpv4Addresses();
    final subnets = <String>{};
    for (final ip in localIps) {
      final parts = ip.split('.');
      if (parts.length == 4) {
        subnets.add('${parts[0]}.${parts[1]}.${parts[2]}');
      }
    }

    // 2. WLED HTTP /json/info probe across local /24 subnet(s).
    final targets = <String>[];
    for (final subnet in subnets) {
      for (var host = 1; host <= 254; host++) {
        final ip = '$subnet.$host';
        if (!localIps.contains(ip)) {
          targets.add(ip);
        }
      }
    }

    final totalWork = 1 + targets.length;
    var done = 1;

    onProgress?.call(
      LanScanProgress(
        stage: targets.isEmpty
            ? 'No local IPv4 subnet found'
            : 'Scanning WLED & ESPHome (${targets.length} hosts)...',
        completed: done,
        total: totalWork,
        found: discovered.values.toList(growable: false),
      ),
    );

    final client = HttpClient()..connectionTimeout = wledHttpTimeout;
    try {
      var cursor = 0;
      Future<void> worker() async {
        while (!_cancelled) {
          final index = cursor++;
          if (index >= targets.length) break;
          final ip = targets[index];
          final found = await _probeWledOrEspHome(
            client: client,
            host: ip,
            timeout: wledHttpTimeout,
          );
          if (found != null) {
            addCandidate(found);
          }
          done++;
          if (done % 8 == 0 || done == totalWork || found != null) {
            onProgress?.call(
              LanScanProgress(
                stage: 'Scanning WLED & ESPHome ($done/$totalWork)...',
                completed: done,
                total: totalWork,
                found: discovered.values.toList(growable: false),
              ),
            );
          }
        }
      }

      final workers = List.generate(
        maxConcurrentHttp.clamp(4, 48),
        (_) => worker(),
      );
      await Future.wait(workers);
    } finally {
      client.close(force: true);
    }

    return discovered.values.toList(growable: false);
  }

  /// Filters out already-registered devices using IP and normalized MAC.
  static List<LightDevice> filterNewDevices(
    List<LightDevice> candidates,
    List<LightDevice> existing,
  ) {
    final keys = _buildDedupKeys(existing);
    final out = <LightDevice>[];
    for (final c in candidates) {
      final mac = _normalizeMac(c.macAddress);
      if (keys.contains('ip:${c.host}')) continue;
      if (mac != null && keys.contains('mac:$mac')) continue;
      out.add(c);
    }
    return out;
  }

  static Set<String> _buildDedupKeys(List<LightDevice> devices) {
    final keys = <String>{};
    for (final d in devices) {
      keys.add('ip:${d.host}');
      final mac = _normalizeMac(d.macAddress);
      if (mac != null) keys.add('mac:$mac');
    }
    return keys;
  }

  static String? _normalizeMac(String? raw) {
    if (raw == null) return null;
    final cleaned = raw.replaceAll(RegExp(r'[^a-fA-F0-9]'), '').toUpperCase();
    return cleaned.isEmpty ? null : cleaned;
  }

  Future<Set<String>> _localIpv4Addresses() async {
    final ips = <String>{};
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (!ip.startsWith('127.') && !ip.startsWith('169.254.')) {
            ips.add(ip);
          }
        }
      }
    } catch (_) {
      // Ignore interface query failures in restricted environments.
    }
    return ips;
  }

  /// Detects an ESPHome `web_server:` HTML landing page and returns its
  /// friendly device name (or `null` if the HTML is not ESPHome).
  static String? parseEspHomeName(String html) {
    final lower = html.toLowerCase();
    final looksLikeEspHome = lower.contains('<esp-app') ||
        lower.contains('esphome-webserver') ||
        lower.contains('esphome.io');
    if (!looksLikeEspHome) return null;

    final match = RegExp(
      r'<title[^>]*>(.*?)</title>',
      caseSensitive: false,
      dotAll: true,
    ).firstMatch(html);
    final title = match?.group(1)?.trim();
    if (title != null &&
        title.isNotEmpty &&
        title.toLowerCase() != 'esphome' &&
        title.toLowerCase() != 'esphome web') {
      return title;
    }
    return 'ESPHome Node';
  }

  /// Parses an initial ESPHome `GET /events` SSE snapshot and returns the first
  /// discovered light entity's `(entityId, friendlyName)` — or `null` if the
  /// node exposes no `light-` entities (e.g. sensor/plug only).
  static (String id, String name)? parseEspHomeLightFromEvents(
    String sseText, {
    String? fallbackName,
  }) {
    String? pingTitle;
    String? firstLightId;
    String? firstLightName;

    for (final rawLine in sseText.split('\n')) {
      final line = rawLine.trim();
      if (!line.startsWith('data:')) continue;
      final payload = line.substring(5).trim();
      if (!payload.startsWith('{')) continue;
      try {
        final json = jsonDecode(payload);
        if (json is! Map<String, dynamic>) continue;
        final title = json['title'];
        if (title is String && title.trim().isNotEmpty) {
          pingTitle = title.trim();
        }
        final id = json['id'];
        final domain = json['domain'];
        String? lightSlug;
        if (id is String && id.startsWith('light/')) {
          lightSlug = id.substring('light/'.length);
        } else if (id is String && id.startsWith('light-')) {
          lightSlug = id.substring('light-'.length);
        } else if (domain == 'light' && id is String && id.isNotEmpty) {
          lightSlug = id;
        }
        if (lightSlug != null && lightSlug.isNotEmpty) {
          firstLightId ??= lightSlug;
          final name = json['name'];
          if (name is String && name.trim().isNotEmpty) {
            firstLightName ??= name.trim();
          }
        }
      } catch (_) {
        // Ignore partial trailing SSE JSON line.
      }
    }

    if (firstLightId == null) return null;
    final lowerLight = firstLightName?.toLowerCase() ?? '';
    final nodeTitle = pingTitle ??
        (fallbackName != null && fallbackName != 'ESPHome Node'
            ? fallbackName
            : null);
    final resolvedName = (firstLightName != null &&
            lowerLight != 'light' &&
            lowerLight != 'led')
        ? firstLightName
        : (nodeTitle ?? firstLightName ?? firstLightId);
    return (firstLightId, resolvedName);
  }

  Future<LightDevice?> _probeWledOrEspHome({
    required HttpClient client,
    required String host,
    required Duration timeout,
  }) async {
    final sw = Stopwatch()..start();
    try {
      final uri = Uri(scheme: 'http', host: host, port: 80, path: '/json/info');
      final req = await client.getUrl(uri).timeout(timeout);
      req.persistentConnection = false;
      try {
        final res = await req.close().timeout(timeout);
        if (res.statusCode == 200) {
          final body =
              await res.transform(utf8.decoder).join().timeout(timeout);
          sw.stop();
          try {
            final json = jsonDecode(body);
            if (json is Map<String, dynamic> &&
                json.containsKey('leds') &&
                json.containsKey('ver')) {
              final leds = json['leds'];
              final count = (leds is Map && leds['count'] is num)
                  ? (leds['count'] as num).toInt().clamp(1, 5000)
                  : 60;
              final name = (json['name'] as String?)?.trim();
              final mac = json['mac'] as String?;
              final id =
                  'wled_${(mac ?? host).replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_').toLowerCase()}';

              return LightDevice(
                id: id,
                name: (name != null && name.isNotEmpty) ? name : 'WLED ($host)',
                protocol: LightProtocol.wled,
                host: host,
                port: 80,
                macAddress: mac,
                reachability: ReachabilityStatus.lanOnly,
                lastRttMs: sw.elapsedMilliseconds,
                lastSeenAt: DateTime.now(),
                streamingEnabled: true,
                capabilities: DeviceCapabilities(
                  supportsRgb: true,
                  supportsCct: false,
                  supportsEffects: true,
                  supportsDdp: true,
                  pixelCount: count,
                ),
                state: const LightState(isOn: true, brightness: 180),
              );
            }
          } catch (_) {
            // Not WLED JSON — fall through to ESPHome check below.
          }
        } else {
          await res.drain<void>();
        }
      } on HttpException {
        // ESPHome web_server often closes `/json/info` with an empty reply
        // instead of 404 — fall through to `_probeEspHome()`.
      }

      // Host responded on port 80, so check if it's an ESPHome `web_server`.
      return await _probeEspHome(
        client: client,
        host: host,
        timeout: timeout,
      );
    } catch (_) {
      return null;
    }
  }

  Future<LightDevice?> _probeEspHome({
    required HttpClient client,
    required String host,
    required Duration timeout,
  }) async {
    final sw = Stopwatch()..start();
    try {
      // Use a dedicated HttpClient with a relaxed connect timeout so the main
      // subnet sweep's short connectionTimeout doesn't abort ESPHome nodes.
      final espClient = HttpClient()
        ..connectionTimeout = const Duration(milliseconds: 1500);
      try {
        final espTimeout = const Duration(milliseconds: 1500);
        final uri = Uri(scheme: 'http', host: host, port: 80, path: '/');
        final req = await espClient.getUrl(uri).timeout(espTimeout);
        req.persistentConnection = false;
        final res = await req.close().timeout(espTimeout);
        if (res.statusCode != 200) {
          await res.drain<void>();
          return null;
        }
        final body =
            await res.transform(utf8.decoder).join().timeout(espTimeout);
        final htmlName = parseEspHomeName(body);
        if (htmlName == null) return null;

        // Give ESP8266/ESP32 web_server a short pause to recycle the TCP socket.
        await Future<void>.delayed(const Duration(milliseconds: 150));
        final sse = await _readEspHomeEventsSnippet(
          espClient,
          host,
          window: const Duration(milliseconds: 2500),
        );
        final light = sse == null
            ? null
            : parseEspHomeLightFromEvents(sse, fallbackName: htmlName);
        if (light == null) return null;

        sw.stop();
        final (lightSlug, friendlyName) = light;
        final id =
            'esphome_${host.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_')}_$lightSlug'
                .replaceAll(RegExp(r'[^a-zA-Z0-9_]'), '_')
                .toLowerCase();

        return LightDevice(
          id: id,
          name: friendlyName,
          protocol: LightProtocol.esphome,
          host: host,
          port: 80,
          // Preserve exact case-sensitive ESPHome REST path (e.g. `light/Light`).
          mdnsName: 'light/$lightSlug',
          reachability: ReachabilityStatus.lanOnly,
          lastRttMs: sw.elapsedMilliseconds,
          lastSeenAt: DateTime.now(),
          capabilities: const DeviceCapabilities(
            supportsRgb: true,
            supportsCct: true,
            pixelCount: 1,
          ),
          state: const LightState(isOn: false, brightness: 180),
        );
      } finally {
        espClient.close(force: true);
      }
    } catch (_) {
      return null;
    }
  }

  Future<String?> _readEspHomeEventsSnippet(
    HttpClient client,
    String host, {
    Duration window = const Duration(milliseconds: 1200),
  }) async {
    final buf = StringBuffer();
    StreamSubscription<String>? sub;
    try {
      final uri = Uri(scheme: 'http', host: host, port: 80, path: '/events');
      final req = await client.getUrl(uri).timeout(window);
      req.persistentConnection = false;
      final res = await req.close().timeout(window);
      if (res.statusCode != 200) {
        await res.drain<void>();
        return null;
      }

      final done = Completer<void>();
      sub = res.transform(utf8.decoder).listen(
        (chunk) {
          buf.write(chunk);
          final s = buf.toString();
          if ((buf.length > 16384 ||
                  s.contains('"id":"light-') ||
                  s.contains('"id":"light/') ||
                  s.contains('"domain":"light"')) &&
              !done.isCompleted) {
            done.complete();
          }
        },
        onError: (_) {
          if (!done.isCompleted) done.complete();
        },
        onDone: () {
          if (!done.isCompleted) done.complete();
        },
      );
      await done.future.timeout(window, onTimeout: () {});
      return buf.toString();
    } catch (_) {
      return buf.isEmpty ? null : buf.toString();
    } finally {
      await sub?.cancel();
    }
  }
}
