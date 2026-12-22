import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../models/color.dart';
import '../models/device.dart';
import 'ddp_packet.dart';
import 'light_driver.dart';

/// Direct LAN WLED driver:
/// - Control plane: HTTP `/json/state` (power, brightness, RGB/CCT, presets, effects)
/// - Streaming plane: UDP/DDP on port `4048` via [sendDdpFrame]
class WledDriver extends LightDriver {
  WledDriver({
    HttpClient? httpClient,
    DdpFramer? framer,
    PerDeviceConcurrencyGate? gate,
  })  : _httpClient = httpClient ?? HttpClient(),
        _framer = framer ?? DdpFramer(),
        _gate = gate ?? PerDeviceConcurrencyGate(maxConcurrentPerDevice: 2);

  final HttpClient _httpClient;
  final DdpFramer _framer;
  final PerDeviceConcurrencyGate _gate;
  RawDatagramSocket? _udpSocket;

  @override
  LightProtocol get protocol => LightProtocol.wled;

  @override
  Future<DriverResult<LightState>> fetchState(
    LightDevice device, {
    Duration timeout = const Duration(milliseconds: 1500),
  }) {
    return _gate.run(device.id, () async {
      final sw = Stopwatch()..start();
      try {
        final uri = Uri(
          scheme: 'http',
          host: device.host,
          port: device.effectivePort,
          path: '/json/state',
        );
        final req = await _httpClient.getUrl(uri).timeout(timeout);
        req.persistentConnection = false;
        final res = await req.close().timeout(timeout);
        final body = await res.transform(utf8.decoder).join().timeout(timeout);
        sw.stop();

        if (res.statusCode < 200 || res.statusCode >= 300) {
          return DriverResult.failure(
            'HTTP ${res.statusCode}',
            reachability: ReachabilityStatus.offline,
            rttMs: sw.elapsedMilliseconds,
          );
        }

        final json = jsonDecode(body) as Map<String, dynamic>;
        return DriverResult.success(
          _parseWledState(json, device.state),
          rttMs: sw.elapsedMilliseconds,
          reachability: ReachabilityStatus.lanOnly,
        );
      } on TimeoutException {
        return DriverResult.failure(
          'WLED HTTP timeout',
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
    });
  }

  @override
  Future<DriverResult<LightState>> applyCommand(
    LightDevice device,
    LightCommand command, {
    Duration timeout = const Duration(milliseconds: 1500),
  }) {
    return _gate.run(device.id, () async {
      final sw = Stopwatch()..start();
      try {
        final uri = Uri(
          scheme: 'http',
          host: device.host,
          port: device.effectivePort,
          path: '/json/state',
        );
        final bodyBytes = utf8.encode(jsonEncode(buildStatePayload(command)));
        final req = await _httpClient.postUrl(uri).timeout(timeout);
        req.persistentConnection = false;
        req.headers.contentType = ContentType.json;
        // Explicit Content-Length avoids chunked encoding, which some WLED
        // ESP8266/ESP32 builds reject or stall on.
        req.contentLength = bodyBytes.length;
        req.add(bodyBytes);
        final res = await req.close().timeout(timeout);
        await res.drain<void>().timeout(timeout);
        sw.stop();

        if (res.statusCode < 200 || res.statusCode >= 300) {
          return DriverResult.failure(
            'HTTP ${res.statusCode}',
            reachability: ReachabilityStatus.offline,
            rttMs: sw.elapsedMilliseconds,
          );
        }

        final next = device.state.copyWith(
          isOn: command.power ?? device.state.isOn,
          brightness: command.brightness ?? device.state.brightness,
          color: command.color ?? device.state.color,
          colorTempKelvin:
              command.colorTempKelvin ?? device.state.colorTempKelvin,
          presetId: command.presetId ?? device.state.presetId,
          effectId: command.effectId ?? device.state.effectId,
          updatedAt: DateTime.now(),
        );
        return DriverResult.success(
          next,
          rttMs: sw.elapsedMilliseconds,
          reachability: ReachabilityStatus.lanOnly,
        );
      } on TimeoutException {
        return DriverResult.failure(
          'WLED HTTP timeout',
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
    });
  }

  /// Fetches the live effect name list from WLED `GET /json/effects`.
  ///
  /// The list index corresponds directly to WLED's segment `fx` ID.
  Future<DriverResult<List<String>>> fetchEffects(
    LightDevice device, {
    Duration timeout = const Duration(milliseconds: 1500),
  }) {
    return _gate.run(device.id, () async {
      final sw = Stopwatch()..start();
      try {
        final uri = Uri(
          scheme: 'http',
          host: device.host,
          port: device.effectivePort,
          path: '/json/effects',
        );
        final req = await _httpClient.getUrl(uri).timeout(timeout);
        req.persistentConnection = false;
        final res = await req.close().timeout(timeout);
        final body = await res.transform(utf8.decoder).join().timeout(timeout);
        sw.stop();

        if (res.statusCode < 200 || res.statusCode >= 300) {
          return DriverResult.failure(
            'HTTP ${res.statusCode}',
            reachability: ReachabilityStatus.offline,
            rttMs: sw.elapsedMilliseconds,
          );
        }

        final decoded = jsonDecode(body);
        if (decoded is! List) {
          return DriverResult.failure(
            'Invalid /json/effects payload',
            reachability: ReachabilityStatus.lanOnly,
            rttMs: sw.elapsedMilliseconds,
          );
        }
        final names = decoded.map((e) => e.toString()).toList(growable: false);
        return DriverResult.success(
          names,
          rttMs: sw.elapsedMilliseconds,
          reachability: ReachabilityStatus.lanOnly,
        );
      } on TimeoutException {
        return DriverResult.failure(
          'WLED effects timeout',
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
    });
  }

  /// Sends a packed RGB frame to the WLED device over UDP/DDP port 4048.
  /// Returns the number of UDP datagrams dispatched.
  Future<int> sendDdpFrame(LightDevice device, Uint8List rgbBytes) async {
    _udpSocket ??= await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    final addr = InternetAddress(device.host);
    final packets = _framer.frameRgb(rgbBytes);
    var sent = 0;
    for (final packet in packets) {
      final bytes = packet.encode();
      final count = _udpSocket!.send(bytes, addr, device.ddpPort);
      if (count > 0) sent++;
    }
    return sent;
  }

  /// Builds WLED `/json/state` request payload from a [LightCommand].
  static Map<String, dynamic> buildStatePayload(LightCommand command) {
    final map = <String, dynamic>{};
    if (command.power != null) map['on'] = command.power;
    if (command.brightness != null) {
      map['bri'] = command.brightness!.clamp(0, 255);
    }
    if (command.presetId != null) {
      map['ps'] = command.presetId;
    }
    final seg = <String, dynamic>{};
    if (command.color != null) {
      seg['col'] = [
        [command.color!.r, command.color!.g, command.color!.b],
      ];
    }
    if (command.colorTempKelvin != null) {
      // WLED expects CCT on 0..255 (0=warm, 255=cool).
      final normalized = ((command.colorTempKelvin! - 2200) / (6500 - 2200) * 255)
          .round()
          .clamp(0, 255);
      seg['cct'] = normalized;
    }
    if (command.effectId != null) {
      seg['fx'] = command.effectId;
    }
    if (seg.isNotEmpty) {
      map['seg'] = [seg];
    }
    return map;
  }

  static LightState _parseWledState(
    Map<String, dynamic> json,
    LightState fallback,
  ) {
    RgbColor color = fallback.color;
    int? effectId = fallback.effectId;
    final segs = json['seg'];
    if (segs is List && segs.isNotEmpty && segs.first is Map) {
      final first = segs.first as Map;
      effectId = (first['fx'] as num?)?.toInt() ?? effectId;
      final col = first['col'];
      if (col is List && col.isNotEmpty && col.first is List) {
        final primary = col.first as List;
        if (primary.length >= 3) {
          color = RgbColor(
            (primary[0] as num).toInt().clamp(0, 255),
            (primary[1] as num).toInt().clamp(0, 255),
            (primary[2] as num).toInt().clamp(0, 255),
          );
        }
      }
    }
    return LightState(
      isOn: json['on'] as bool? ?? fallback.isOn,
      brightness: (json['bri'] as num?)?.toInt().clamp(0, 255) ??
          fallback.brightness,
      color: color,
      presetId: (json['ps'] as num?)?.toInt() ?? fallback.presetId,
      effectId: effectId,
      updatedAt: DateTime.now(),
    );
  }

  @override
  Future<void> dispose() async {
    _udpSocket?.close();
    _udpSocket = null;
    _httpClient.close(force: true);
  }
}
