import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/drivers/esphome_driver.dart';
import '../../core/drivers/ha_sync.dart';
import '../../core/drivers/light_driver.dart';
import '../../core/drivers/mock_driver.dart';
import '../../core/drivers/wiz_driver.dart';
import '../../core/drivers/wled_driver.dart';
import '../../core/engine/engine_protocol.dart';
import '../../core/engine/lumis_engine.dart';
import '../../core/models/color.dart';
import '../../core/models/device.dart';
import '../../core/models/scene.dart';
import '../../data/registry/device_registry.dart';
import '../../data/registry/seed_data.dart';

/// Manages local-first room/device state, optimistic UI updates, driver
/// dispatch, and synchronization with the background [LumisEngineController].
class RoomController extends ChangeNotifier {
  RoomController({
    required this._registry,
    required this._engine,
    Map<LightProtocol, LightDriver>? drivers,
    this._haSync = const NoOpHomeAssistantSync(),
    bool useMockDrivers = true,
  }) : _drivers = drivers ?? _defaultDrivers(useMockDrivers);

  final DeviceRegistryStore _registry;
  final LumisEngineController _engine;
  final HomeAssistantSyncAdapter _haSync;
  final Map<LightProtocol, LightDriver> _drivers;

  List<RoomRecord> _rooms = const [];
  List<LightDevice> _devices = const [];
  List<ScenePreset> _scenes = const [];
  String _selectedRoomId = '';
  bool _loaded = false;
  bool _haReachable = false;
  bool _liveUdpEnabled = false;
  int _targetFps = 45;
  EffectMode _activeEffect = EffectMode.spectrum;
  RgbColor _effectColor = const RgbColor(72, 180, 255);
  int _effectBrightness = 210;

  List<RoomRecord> get rooms => _rooms;
  List<LightDevice> get devices => _devices;
  List<ScenePreset> get scenes => _scenes;
  String get selectedRoomId => _selectedRoomId;
  bool get isLoaded => _loaded;
  bool get haReachable => _haReachable;
  bool get liveUdpEnabled => _liveUdpEnabled;
  int get targetFps => _targetFps;
  EffectMode get activeEffect => _activeEffect;
  RgbColor get effectColor => _effectColor;
  int get effectBrightness => _effectBrightness;

  LumisEngineController get engine => _engine;

  List<LightDevice> devicesForRoom(String roomId) =>
      _devices.where((d) => d.roomId == roomId).toList(growable: false);

  List<ScenePreset> scenesForRoom(String roomId) =>
      _scenes.where((s) => s.roomId == roomId).toList(growable: false);

  List<StreamTarget> get streamTargets => _devices
      .where((d) => d.streamingEnabled && d.capabilities.supportsDdp)
      .map(
        (d) => StreamTarget(
          deviceId: d.id,
          host: d.host,
          port: d.ddpPort,
          pixelCount: d.capabilities.pixelCount,
        ),
      )
      .toList(growable: false);

  static Map<LightProtocol, LightDriver> _defaultDrivers(bool useMock) {
    if (useMock) {
      final mock = MockLightDriver(failDeviceIds: const {'esphome_floor_uplight'});
      return {
        LightProtocol.wled: mock,
        LightProtocol.wiz: mock,
        LightProtocol.esphome: mock,
        LightProtocol.mock: mock,
      };
    }
    return {
      LightProtocol.wled: WledDriver(),
      LightProtocol.wiz: WizDriver(),
      LightProtocol.esphome: EspHomeDriver(),
      LightProtocol.mock: MockLightDriver(),
    };
  }

  Future<void> init() async {
    final stored = await _registry.load();
    final snapshot = stored ?? createSeedRegistry();
    _rooms = [...snapshot.rooms]
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    _devices = [...snapshot.devices];
    _scenes = [...snapshot.scenes];
    if (_rooms.isNotEmpty) {
      _selectedRoomId = _rooms.first.id;
    }
    _loaded = true;
    notifyListeners();

    if (stored == null) {
      unawaited(_persist());
    }

    await _engine.init(
      targetFps: _targetFps,
      effectMode: _activeEffect,
      primaryColor: _effectColor,
      brightness: _effectBrightness,
      liveUdpEnabled: _liveUdpEnabled,
      targets: streamTargets,
    );

    // Best-effort HA probe; never blocks rooms or controls.
    unawaited(_probeHa());
  }

  Future<void> _probeHa() async {
    final reachable = await _haSync.isReachable();
    if (reachable != _haReachable) {
      _haReachable = reachable;
      notifyListeners();
    }
  }

  void selectRoom(String roomId) {
    if (_selectedRoomId == roomId) return;
    _selectedRoomId = roomId;
    notifyListeners();
  }

  Future<void> togglePower(String deviceId, bool on) =>
      _dispatch(deviceId, LightCommand(power: on));

  Future<void> setBrightness(String deviceId, int brightness) =>
      _dispatch(deviceId, LightCommand(brightness: brightness.clamp(0, 255)));

  Future<void> setColor(String deviceId, RgbColor color) =>
      _dispatch(deviceId, LightCommand(power: true, color: color));

  Future<void> applyScene(ScenePreset scene) async {
    final roomDevices = devicesForRoom(scene.roomId);
    for (final device in roomDevices) {
      await _dispatch(
        device.id,
        LightCommand(
          power: true,
          brightness: scene.brightness,
          color: scene.color,
          colorTempKelvin: scene.colorTempKelvin,
        ),
      );
    }
    if (scene.effectMode != EffectMode.off) {
      setEffectMode(scene.effectMode);
      setEffectColor(scene.color);
      _engine.start();
    }
  }

  Future<void> probeAllDevices() async {
    for (final device in List<LightDevice>.from(_devices)) {
      final driver = _drivers[device.protocol];
      if (driver == null) continue;
      final res = await driver.ping(device);
      _updateDevice(
        device.id,
        (d) => d.copyWith(
          reachability: res.reachability,
          lastRttMs: res.rttMs ?? d.lastRttMs,
          lastSeenAt: res.ok ? DateTime.now() : d.lastSeenAt,
        ),
      );
    }
    await _persist();
  }

  void toggleStreamingForDevice(String deviceId, bool enabled) {
    _updateDevice(deviceId, (d) => d.copyWith(streamingEnabled: enabled));
    _engine.configure(targets: streamTargets);
    unawaited(_persist());
  }

  void setTargetFps(int fps) {
    _targetFps = fps.clamp(15, 90);
    _engine.configure(targetFps: _targetFps);
    notifyListeners();
  }

  void setEffectMode(EffectMode mode) {
    _activeEffect = mode;
    _engine.configure(effectMode: mode);
    notifyListeners();
  }

  void setEffectColor(RgbColor color) {
    _effectColor = color;
    _engine.configure(primaryColor: color);
    notifyListeners();
  }

  void setEffectBrightness(int brightness) {
    _effectBrightness = brightness.clamp(0, 255);
    _engine.configure(brightness: _effectBrightness);
    notifyListeners();
  }

  void setLiveUdpEnabled(bool enabled) {
    _liveUdpEnabled = enabled;
    _engine.configure(liveUdpEnabled: enabled, targets: streamTargets);
    notifyListeners();
  }

  Future<void> _dispatch(String deviceId, LightCommand command) async {
    final idx = _devices.indexWhere((d) => d.id == deviceId);
    if (idx == -1) return;
    final device = _devices[idx];

    // Optimistic local state update for instant offline feel.
    _updateDevice(
      deviceId,
      (d) => d.copyWith(
        state: d.state.copyWith(
          isOn: command.power ?? d.state.isOn,
          brightness: command.brightness ?? d.state.brightness,
          color: command.color ?? d.state.color,
          colorTempKelvin: command.colorTempKelvin ?? d.state.colorTempKelvin,
          updatedAt: DateTime.now(),
        ),
      ),
    );

    final driver = _drivers[device.protocol];
    if (driver == null) return;

    final result = await driver.applyCommand(device, command);
    _updateDevice(
      deviceId,
      (d) => d.copyWith(
        state: result.ok && result.value != null ? result.value! : d.state,
        reachability: result.reachability,
        lastRttMs: result.rttMs ?? d.lastRttMs,
        lastSeenAt: result.ok ? DateTime.now() : d.lastSeenAt,
      ),
    );
    await _persist();
  }

  void _updateDevice(
    String deviceId,
    LightDevice Function(LightDevice) transform,
  ) {
    final idx = _devices.indexWhere((d) => d.id == deviceId);
    if (idx == -1) return;
    final updated = List<LightDevice>.from(_devices);
    updated[idx] = transform(updated[idx]);
    _devices = updated;
    notifyListeners();
  }

  Future<void> _persist() => _registry.save(
        RegistrySnapshot(
          rooms: _rooms,
          devices: _devices,
          scenes: _scenes,
          savedAt: DateTime.now(),
        ),
      );

  @override
  Future<void> dispose() async {
    for (final driver in _drivers.values.toSet()) {
      await driver.dispose();
    }
    super.dispose();
  }
}
