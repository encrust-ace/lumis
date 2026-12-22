import '../models/device.dart';
import 'light_driver.dart';

/// Deterministic in-memory mock driver for offline UI development, preview,
/// and unit tests.
class MockLightDriver extends LightDriver {
  MockLightDriver({
    this.simulatedLatency = const Duration(milliseconds: 18),
    this.failDeviceIds = const {},
  });

  final Duration simulatedLatency;
  final Set<String> failDeviceIds;
  final Map<String, LightState> _states = {};

  @override
  LightProtocol get protocol => LightProtocol.mock;

  @override
  Future<DriverResult<LightState>> fetchState(
    LightDevice device, {
    Duration timeout = const Duration(milliseconds: 800),
  }) async {
    await Future<void>.delayed(simulatedLatency);
    if (failDeviceIds.contains(device.id)) {
      return DriverResult.failure(
        'Simulated timeout',
        reachability: ReachabilityStatus.timeout,
        rttMs: timeout.inMilliseconds,
      );
    }
    final state = _states.putIfAbsent(device.id, () => device.state);
    return DriverResult.success(
      state,
      rttMs: simulatedLatency.inMilliseconds,
      reachability: device.reachability == ReachabilityStatus.unknown
          ? ReachabilityStatus.reachable
          : device.reachability,
    );
  }

  @override
  Future<DriverResult<LightState>> applyCommand(
    LightDevice device,
    LightCommand command, {
    Duration timeout = const Duration(milliseconds: 800),
  }) async {
    await Future<void>.delayed(simulatedLatency);
    if (failDeviceIds.contains(device.id)) {
      return DriverResult.failure(
        'Simulated timeout',
        reachability: ReachabilityStatus.timeout,
        rttMs: timeout.inMilliseconds,
      );
    }
    final current = _states[device.id] ?? device.state;
    final next = current.copyWith(
      isOn: command.power ?? current.isOn,
      brightness: command.brightness ?? current.brightness,
      color: command.color ?? current.color,
      colorTempKelvin: command.colorTempKelvin ?? current.colorTempKelvin,
      presetId: command.presetId ?? current.presetId,
      effectId: command.effectId ?? current.effectId,
      updatedAt: DateTime.now(),
    );
    _states[device.id] = next;
    return DriverResult.success(
      next,
      rttMs: simulatedLatency.inMilliseconds,
      reachability: ReachabilityStatus.reachable,
    );
  }
}
