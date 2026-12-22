import 'dart:async';

import '../models/color.dart';
import '../models/device.dart';

/// Standard outcome returned by every [LightDriver] operation.
///
/// Drivers must never throw on normal LAN timeouts or offline devices; instead
/// they return a typed failure with an updated [ReachabilityStatus] so the UI
/// can degrade gracefully.
class DriverResult<T> {
  const DriverResult._({
    required this.ok,
    this.value,
    this.error,
    this.reachability = ReachabilityStatus.reachable,
    this.rttMs,
  });

  final bool ok;
  final T? value;
  final String? error;
  final ReachabilityStatus reachability;
  final int? rttMs;

  factory DriverResult.success(
    T value, {
    int? rttMs,
    ReachabilityStatus reachability = ReachabilityStatus.reachable,
  }) =>
      DriverResult._(
        ok: true,
        value: value,
        rttMs: rttMs,
        reachability: reachability,
      );

  factory DriverResult.failure(
    String error, {
    ReachabilityStatus reachability = ReachabilityStatus.timeout,
    int? rttMs,
  }) =>
      DriverResult._(
        ok: false,
        error: error,
        reachability: reachability,
        rttMs: rttMs,
      );
}

/// Optional partial state update sent to a device.
class LightCommand {
  const LightCommand({
    this.power,
    this.brightness,
    this.color,
    this.colorTempKelvin,
    this.presetId,
    this.effectId,
  });

  final bool? power;
  final int? brightness;
  final RgbColor? color;
  final int? colorTempKelvin;
  final int? presetId;
  final int? effectId;

  bool get isEmpty =>
      power == null &&
      brightness == null &&
      color == null &&
      colorTempKelvin == null &&
      presetId == null &&
      effectId == null;
}

/// Unified direct-LAN driver contract for WLED, WiZ, ESPHome, and mock devices.
abstract class LightDriver {
  LightProtocol get protocol;

  /// Probes device reachability and returns its current [LightState].
  Future<DriverResult<LightState>> fetchState(
    LightDevice device, {
    Duration timeout = const Duration(milliseconds: 800),
  });

  /// Applies a [LightCommand] directly over the local network.
  Future<DriverResult<LightState>> applyCommand(
    LightDevice device,
    LightCommand command, {
    Duration timeout = const Duration(milliseconds: 800),
  });

  /// Optional lightweight reachability ping (used by diagnostics/fallback).
  Future<DriverResult<bool>> ping(
    LightDevice device, {
    Duration timeout = const Duration(milliseconds: 600),
  }) async {
    final result = await fetchState(device, timeout: timeout);
    return result.ok
        ? DriverResult.success(
            true,
            rttMs: result.rttMs,
            reachability: result.reachability,
          )
        : DriverResult.failure(
            result.error ?? 'unreachable',
            reachability: result.reachability,
            rttMs: result.rttMs,
          );
  }

  /// Releases any sockets or HTTP clients owned by this driver.
  Future<void> dispose() async {}
}

/// Per-device async semaphore ensuring constrained UDP bulbs (e.g. WiZ) are
/// never flooded with overlapping requests.
class PerDeviceConcurrencyGate {
  PerDeviceConcurrencyGate({this.maxConcurrentPerDevice = 1});

  final int maxConcurrentPerDevice;
  final Map<String, int> _inFlight = {};
  final Map<String, List<Completer<void>>> _queues = {};

  Future<T> run<T>(String deviceId, Future<T> Function() action) async {
    await _acquire(deviceId);
    try {
      return await action();
    } finally {
      _release(deviceId);
    }
  }

  Future<void> _acquire(String deviceId) async {
    final active = _inFlight[deviceId] ?? 0;
    if (active < maxConcurrentPerDevice) {
      _inFlight[deviceId] = active + 1;
      return;
    }
    final completer = Completer<void>();
    _queues.putIfAbsent(deviceId, () => []).add(completer);
    await completer.future;
  }

  void _release(String deviceId) {
    final queue = _queues[deviceId];
    if (queue != null && queue.isNotEmpty) {
      final next = queue.removeAt(0);
      next.complete();
      return;
    }
    final active = (_inFlight[deviceId] ?? 1) - 1;
    if (active <= 0) {
      _inFlight.remove(deviceId);
      _queues.remove(deviceId);
    } else {
      _inFlight[deviceId] = active;
    }
  }

  int activeCount(String deviceId) => _inFlight[deviceId] ?? 0;
}
