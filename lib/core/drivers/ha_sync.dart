import '../models/device.dart';

/// Optional, best-effort Home Assistant state import/export contract.
///
/// Lumis never requires Home Assistant to be reachable for room controls,
/// scenes, or real-time LED streaming.
abstract class HomeAssistantSyncAdapter {
  Future<bool> isReachable();

  /// Pulls entity states mapped by `haEntityId` and returns updated snapshots.
  Future<Map<String, LightState>> importStates(List<LightDevice> devices);

  /// Pushes current local state snapshots to HA on a best-effort basis.
  Future<int> exportStates(List<LightDevice> devices);
}

/// Offline no-op implementation used when HA sync is disabled or unreachable.
class NoOpHomeAssistantSync implements HomeAssistantSyncAdapter {
  const NoOpHomeAssistantSync();

  @override
  Future<bool> isReachable() async => false;

  @override
  Future<Map<String, LightState>> importStates(
    List<LightDevice> devices,
  ) async =>
      const {};

  @override
  Future<int> exportStates(List<LightDevice> devices) async => 0;
}
