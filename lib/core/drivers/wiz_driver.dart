import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/color.dart';
import '../models/device.dart';
import 'light_driver.dart';

/// Function signature for sending a single WiZ UDP JSON request and awaiting
/// its response. Injectable for unit testing without live sockets.
typedef WizUdpTransport = Future<Map<String, dynamic>> Function(
  String host,
  int port,
  Map<String, dynamic> payload,
  Duration timeout,
);

/// Direct local WiZ driver over UDP port `38899` using JSON
/// (`getPilot` / `setPilot`).
///
/// Enforces short timeouts (500–1000ms) and a per-device concurrency limit
/// (`maxConcurrentPerDevice = 1`) because WiZ bulbs drop packets if polled or
/// commanded concurrently.
class WizDriver extends LightDriver {
  WizDriver({
    WizUdpTransport? transport,
    PerDeviceConcurrencyGate? gate,
  })  : _transport = transport ?? _defaultUdpTransport,
        _gate = gate ?? PerDeviceConcurrencyGate(maxConcurrentPerDevice: 1);

  static const int defaultPort = 38899;

  /// Standard built-in WiZ scene catalog (`sceneId` 1..32).
  ///
  /// WiZ bulbs do not expose a LAN endpoint to query scene names dynamically.
  static const Map<int, String> builtInScenes = {
    1: 'Ocean',
    2: 'Romance',
    3: 'Sunset',
    4: 'Party',
    5: 'Fireplace',
    6: 'Cozy',
    7: 'Forest',
    8: 'Pastel Colors',
    9: 'Wake up',
    10: 'Bedtime',
    11: 'Warm White',
    12: 'Daylight',
    13: 'Cool white',
    14: 'Night light',
    15: 'Focus',
    16: 'Relax',
    17: 'True colors',
    18: 'TV time',
    19: 'Plantgrowth',
    20: 'Spring',
    21: 'Summer',
    22: 'Fall',
    23: 'Deepdive',
    24: 'Jungle',
    25: 'Mojito',
    26: 'Club',
    27: 'Christmas',
    28: 'Halloween',
    29: 'Candlelight',
    30: 'Golden white',
    31: 'Pulse',
    32: 'Steampunk',
  };

  final WizUdpTransport _transport;
  final PerDeviceConcurrencyGate _gate;

  @override
  LightProtocol get protocol => LightProtocol.wiz;

  @override
  Future<DriverResult<LightState>> fetchState(
    LightDevice device, {
    Duration timeout = const Duration(milliseconds: 700),
  }) {
    final bounded = _clampTimeout(timeout);
    return _gate.run(device.id, () async {
      final sw = Stopwatch()..start();
      try {
        final response = await _transport(
          device.host,
          device.effectivePort,
          const {'method': 'getPilot', 'params': <String, dynamic>{}},
          bounded,
        );
        sw.stop();
        final result = response['result'];
        if (result is! Map<String, dynamic>) {
          return DriverResult.failure(
            'Invalid WiZ getPilot response',
            reachability: ReachabilityStatus.timeout,
            rttMs: sw.elapsedMilliseconds,
          );
        }
        return DriverResult.success(
          parsePilot(result, device.state),
          rttMs: sw.elapsedMilliseconds,
          reachability: ReachabilityStatus.lanOnly,
        );
      } on TimeoutException {
        return DriverResult.failure(
          'WiZ UDP timeout (${bounded.inMilliseconds}ms)',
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
    Duration timeout = const Duration(milliseconds: 700),
  }) {
    final bounded = _clampTimeout(timeout);
    return _gate.run(device.id, () async {
      final sw = Stopwatch()..start();
      try {
        final payload = buildSetPilotPayload(command);
        final response = await _transport(
          device.host,
          device.effectivePort,
          payload,
          bounded,
        );
        sw.stop();
        final ok = (response['result'] is Map &&
                (response['result'] as Map)['success'] == true) ||
            response['error'] == null;
        if (!ok) {
          return DriverResult.failure(
            'WiZ setPilot error: ${response['error']}',
            reachability: ReachabilityStatus.lanOnly,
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
          updatedAt: DateTime.now(),
        );
        return DriverResult.success(
          next,
          rttMs: sw.elapsedMilliseconds,
          reachability: ReachabilityStatus.lanOnly,
        );
      } on TimeoutException {
        return DriverResult.failure(
          'WiZ UDP timeout (${bounded.inMilliseconds}ms)',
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

  /// Ensures WiZ UDP timeouts always stay within 500–1000ms.
  static Duration _clampTimeout(Duration timeout) {
    final ms = timeout.inMilliseconds.clamp(500, 1000);
    return Duration(milliseconds: ms);
  }

  /// Builds the WiZ `setPilot` JSON payload from a normalized [LightCommand].
  static Map<String, dynamic> buildSetPilotPayload(LightCommand command) {
    final params = <String, dynamic>{};
    if (command.power != null) params['state'] = command.power;
    if (command.brightness != null) {
      // WiZ dimming expects 10..100.
      final dimming = ((command.brightness!.clamp(0, 255) / 255) * 90 + 10)
          .round()
          .clamp(10, 100);
      params['dimming'] = dimming;
    }
    if (command.color != null) {
      params['r'] = command.color!.r;
      params['g'] = command.color!.g;
      params['b'] = command.color!.b;
    } else if (command.colorTempKelvin != null) {
      params['temp'] = command.colorTempKelvin!.clamp(2200, 6500);
    }
    if (command.presetId != null) {
      params['sceneId'] = command.presetId;
    }
    return {'method': 'setPilot', 'params': params};
  }

  /// Parses WiZ `getPilot` result object into [LightState].
  static LightState parsePilot(
    Map<String, dynamic> result,
    LightState fallback,
  ) {
    final dimming = (result['dimming'] as num?)?.toInt();
    final brightness = dimming == null
        ? fallback.brightness
        : (((dimming.clamp(10, 100) - 10) / 90) * 255).round().clamp(0, 255);

    RgbColor color = fallback.color;
    if (result.containsKey('r') &&
        result.containsKey('g') &&
        result.containsKey('b')) {
      color = RgbColor(
        (result['r'] as num).toInt().clamp(0, 255),
        (result['g'] as num).toInt().clamp(0, 255),
        (result['b'] as num).toInt().clamp(0, 255),
      );
    }

    return LightState(
      isOn: result['state'] as bool? ?? fallback.isOn,
      brightness: brightness,
      color: color,
      colorTempKelvin:
          (result['temp'] as num?)?.toInt() ?? fallback.colorTempKelvin,
      presetId: (result['sceneId'] as num?)?.toInt() ?? fallback.presetId,
      updatedAt: DateTime.now(),
    );
  }

  static Future<Map<String, dynamic>> _defaultUdpTransport(
    String host,
    int port,
    Map<String, dynamic> payload,
    Duration timeout,
  ) async {
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    final completer = Completer<Map<String, dynamic>>();
    StreamSubscription<RawSocketEvent>? sub;
    try {
      sub = socket.listen((event) {
        if (event == RawSocketEvent.read) {
          final dg = socket.receive();
          if (dg == null || completer.isCompleted) return;
          try {
            final decoded =
                jsonDecode(utf8.decode(dg.data)) as Map<String, dynamic>;
            completer.complete(decoded);
          } catch (e) {
            completer.completeError(e);
          }
        }
      });

      final bytes = utf8.encode(jsonEncode(payload));
      socket.send(bytes, InternetAddress(host), port);
      return await completer.future.timeout(timeout);
    } finally {
      await sub?.cancel();
      socket.close();
    }
  }
}
