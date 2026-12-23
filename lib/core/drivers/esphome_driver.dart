import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/color.dart';
import '../models/device.dart';
import 'light_driver.dart';

/// Optional local HTTP fallback driver for ESPHome devices exposing
/// `web_server:` REST endpoints (`/light/<id>`).
///
/// Designed to fail fast without blocking the UI when the node is offline.
class EspHomeDriver extends LightDriver {
  EspHomeDriver({HttpClient? httpClient})
      : _httpClient = httpClient ?? HttpClient();

  final HttpClient _httpClient;

  @override
  LightProtocol get protocol => LightProtocol.esphome;

  String _entityPath(LightDevice device) {
    // Preserve exact case-sensitive REST path stored by scanner (e.g. `light/Light`).
    final storedPath = device.mdnsName;
    if (storedPath != null && storedPath.startsWith('light/')) {
      return '/$storedPath';
    }
    final discovered = RegExp(r'^esphome_\d+_\d+_\d+_\d+_(.+)$')
        .firstMatch(device.id);
    if (discovered != null) {
      return '/light/${discovered.group(1)}';
    }
    final slug = device.id.replaceAll('_', '-');
    return '/light/$slug';
  }

  @override
  Future<DriverResult<LightState>> fetchState(
    LightDevice device, {
    Duration timeout = const Duration(milliseconds: 1500),
  }) async {
    final sw = Stopwatch()..start();
    try {
      final uri = Uri(
        scheme: 'http',
        host: device.host,
        port: device.effectivePort,
        path: _entityPath(device),
      );
      final req = await _httpClient.getUrl(uri).timeout(timeout);
      req.persistentConnection = false;
      final res = await req.close().timeout(timeout);
      final body = await res.transform(utf8.decoder).join().timeout(timeout);
      sw.stop();

      if (res.statusCode < 200 || res.statusCode >= 300) {
        return DriverResult.failure(
          'ESPHome HTTP ${res.statusCode}',
          reachability: ReachabilityStatus.offline,
          rttMs: sw.elapsedMilliseconds,
        );
      }

      final json = jsonDecode(body) as Map<String, dynamic>;
      final isOn = (json['state'] as String?)?.toUpperCase() == 'ON';
      final bri =
          (json['brightness'] as num?)?.toInt().clamp(0, 255) ??
              device.state.brightness;
      var color = device.state.color;
      final col = json['color'];
      if (col is Map<String, dynamic> &&
          col['r'] is num &&
          col['g'] is num &&
          col['b'] is num) {
        color = RgbColor(
          (col['r'] as num).toInt().clamp(0, 255),
          (col['g'] as num).toInt().clamp(0, 255),
          (col['b'] as num).toInt().clamp(0, 255),
        );
      }

      return DriverResult.success(
        device.state.copyWith(
          isOn: isOn,
          brightness: bri,
          color: color,
          updatedAt: DateTime.now(),
        ),
        rttMs: sw.elapsedMilliseconds,
        reachability: ReachabilityStatus.lanOnly,
      );
    } on TimeoutException {
      return DriverResult.failure(
        'ESPHome timeout',
        reachability: ReachabilityStatus.timeout,
        rttMs: sw.elapsedMilliseconds,
      );
    } on SocketException catch (e) {
      return DriverResult.failure(
        e.message,
        reachability: ReachabilityStatus.offline,
        rttMs: sw.elapsedMilliseconds,
      );
    } catch (e) {
      return DriverResult.failure(
        e.toString(),
        reachability: ReachabilityStatus.offline,
        rttMs: sw.elapsedMilliseconds,
      );
    }
  }

  @override
  Future<DriverResult<LightState>> applyCommand(
    LightDevice device,
    LightCommand command, {
    Duration timeout = const Duration(milliseconds: 1500),
  }) async {
    final sw = Stopwatch()..start();
    try {
      final action = command.power == false ? 'turn_off' : 'turn_on';
      final query = <String, String>{};
      if (command.brightness != null) {
        query['brightness'] = command.brightness!.clamp(0, 255).toString();
      }
      if (command.color != null) {
        query['r'] = command.color!.r.toString();
        query['g'] = command.color!.g.toString();
        query['b'] = command.color!.b.toString();
      }
      final uri = Uri(
        scheme: 'http',
        host: device.host,
        port: device.effectivePort,
        path: '${_entityPath(device)}/$action',
        queryParameters: query.isEmpty ? null : query,
      );
      final req = await _httpClient.postUrl(uri).timeout(timeout);
      req.persistentConnection = false;
      final res = await req.close().timeout(timeout);
      await res.drain<void>().timeout(timeout);
      sw.stop();

      if (res.statusCode < 200 || res.statusCode >= 300) {
        return DriverResult.failure(
          'ESPHome HTTP ${res.statusCode}',
          reachability: ReachabilityStatus.offline,
          rttMs: sw.elapsedMilliseconds,
        );
      }

      return DriverResult.success(
        device.state.copyWith(
          isOn: command.power ?? device.state.isOn,
          brightness: command.brightness ?? device.state.brightness,
          color: command.color ?? device.state.color,
          updatedAt: DateTime.now(),
        ),
        rttMs: sw.elapsedMilliseconds,
        reachability: ReachabilityStatus.lanOnly,
      );
    } on TimeoutException {
      return DriverResult.failure(
        'ESPHome timeout',
        reachability: ReachabilityStatus.timeout,
        rttMs: sw.elapsedMilliseconds,
      );
    } on SocketException catch (e) {
      return DriverResult.failure(
        e.message,
        reachability: ReachabilityStatus.offline,
        rttMs: sw.elapsedMilliseconds,
      );
    } catch (e) {
      return DriverResult.failure(
        e.toString(),
        reachability: ReachabilityStatus.offline,
        rttMs: sw.elapsedMilliseconds,
      );
    }
  }

  @override
  Future<void> dispose() async {
    _httpClient.close(force: true);
  }
}
