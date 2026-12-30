import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/drivers/esphome_driver.dart';
import '../../core/drivers/ha_sync.dart';
import '../../core/drivers/lan_scanner.dart';
import '../../core/drivers/light_driver.dart';
import '../../core/drivers/mock_driver.dart';
import '../../core/drivers/wiz_driver.dart';
import '../../core/drivers/wled_driver.dart';
import '../../core/engine/engine_protocol.dart';
import '../../core/engine/lumis_engine.dart';
import '../../core/engine/screen_sync_sampler.dart';
import '../../core/models/color.dart';
import '../../core/models/device.dart';
import '../../core/models/scene.dart';
import '../../data/registry/device_registry.dart';
import '../effects/monitor_sync_controller.dart';

/// Manages local-first room/device inventory (full add/scan/edit/remove),
/// optimistic UI updates, direct LAN driver dispatch, and background
/// [LumisEngineController] synchronization.
class RoomController extends ChangeNotifier {
  RoomController({
    required this._registry,
    required this._engine,
    Map<LightProtocol, LightDriver>? drivers,
    this._haSync = const NoOpHomeAssistantSync(),
    LanScanner? scanner,
    bool useMockDrivers = false,
  }) : _scanner = scanner ?? LanScanner(),
       _drivers = drivers ?? _defaultDrivers(useMockDrivers);

  final DeviceRegistryStore _registry;
  final LumisEngineController _engine;
  final HomeAssistantSyncAdapter _haSync;
  final LanScanner _scanner;
  final Map<LightProtocol, LightDriver> _drivers;

  List<RoomRecord> _rooms = const [];
  List<LightDevice> _devices = const [];
  List<ScenePreset> _scenes = const [];
  String _selectedRoomId = '';
  bool _loaded = false;
  bool _haReachable = false;
  bool _probing = false;
  int _targetFps = 30;
  EffectMode _activeEffect = EffectMode.scroll;
  RgbColor _effectColor = const RgbColor(72, 180, 255);
  int _effectBrightness = 210;
  GainMode _gainMode = GainMode.auto;
  double _manualGain = 1.0;
  double _noiseGate = 0.05;
  String _gradientId = 'blade';
  bool _mirror = true;
  double _blur = 1.6;
  double _decay = 0.88;
  double _speed = 1.0;
  final Map<String, Map<int, String>> _deviceEffects = {};
  final Set<String> _loadingEffects = {};
  int _configRevisionMs = 0;
  bool _suppressConfigBroadcast = false;
  VoidCallback? onLocalConfigChanged;
  void Function(String deviceId, LightState state)? onLocalDeviceStateChanged;

  List<RoomRecord> get rooms => _rooms;
  List<LightDevice> get devices => _devices;
  List<ScenePreset> get scenes => _scenes;
  String get selectedRoomId => _selectedRoomId;
  bool get isLoaded => _loaded;
  bool get haReachable => _haReachable;
  int get targetFps => _targetFps;
  EffectMode get activeEffect => _activeEffect;
  RgbColor get effectColor => _effectColor;
  int get effectBrightness => _effectBrightness;
  GainMode get gainMode => _gainMode;
  double get manualGain => _manualGain;
  double get noiseGate => _noiseGate;
  String get gradientId => _gradientId;
  bool get mirror => _mirror;
  double get blur => _blur;
  double get decay => _decay;
  double get speed => _speed;

  LumisEngineController get engine => _engine;

  List<LightDevice> devicesForRoom(String roomId) =>
      _devices.where((d) => d.roomId == roomId).toList(growable: false);

  List<ScenePreset> scenesForRoom(String roomId) =>
      _scenes.where((s) => s.roomId == roomId).toList(growable: false);

  int _effectsTabIndex = 0;
  Set<String> _videoSyncDeviceIds = const {};

  int get effectsTabIndex => _effectsTabIndex;
  Set<String> get videoSyncDeviceIds => _videoSyncDeviceIds;

  void setEffectsTabIndex(int index) {
    final clamped = index.clamp(0, 1);
    if (clamped == _effectsTabIndex) return;
    _effectsTabIndex = clamped;
    notifyListeners();
  }

  /// Marks devices currently driven by Monitor/Video Sync so the Audio engine
  /// automatically pauses streaming to them (Option A: Video Sync priority).
  void setVideoSyncDeviceIds(Set<String> ids) {
    if (_videoSyncDeviceIds.length == ids.length &&
        _videoSyncDeviceIds.containsAll(ids)) {
      return;
    }
    _videoSyncDeviceIds = Set<String>.unmodifiable(ids);
    _engine.configure(targets: streamTargets);
    notifyListeners();
  }

  List<StreamTarget> get streamTargets => _devices
      .where(
        (d) =>
            d.streamingEnabled &&
            d.capabilities.supportsDdp &&
            !_videoSyncDeviceIds.contains(d.id),
      )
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
      final mock = MockLightDriver();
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
    final snapshot = stored ?? RegistrySnapshot.empty();
    _rooms = [...snapshot.rooms]
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    _devices = [...snapshot.devices];
    _scenes = [...snapshot.scenes];
    if (_rooms.isNotEmpty) {
      _selectedRoomId = _rooms.first.id;
    }
    _loaded = true;
    notifyListeners();

    await _engine.init(
      targetFps: _targetFps,
      effectMode: _activeEffect,
      primaryColor: _effectColor,
      brightness: _effectBrightness,
      targets: streamTargets,
    );
    _engine.configure(
      gainMode: _gainMode,
      manualGain: _manualGain,
      noiseGate: _noiseGate,
      gradientId: _gradientId,
      mirror: _mirror,
      blur: _blur,
      decay: _decay,
      speed: _speed,
    );

    // Best-effort HA probe & initial live LAN state refresh (never blocks UI).
    unawaited(_probeHa());
    unawaited(probeAllDevices());
  }

  Future<void> _probeHa() async {
    final reachable = await _haSync.isReachable();
    if (reachable != _haReachable) {
      _haReachable = reachable;
      notifyListeners();
    }
  }

  // ---------------------------------------------------------------------------
  // Room CRUD
  // ---------------------------------------------------------------------------

  void selectRoom(String roomId) {
    if (_selectedRoomId == roomId) return;
    _selectedRoomId = roomId;
    notifyListeners();
  }

  Future<RoomRecord> addRoom(String name) async {
    final trimmed = name.trim();
    final slug = _slugify(trimmed.isEmpty ? 'room' : trimmed);
    var id = slug;
    var n = 2;
    while (_rooms.any((r) => r.id == id)) {
      id = '${slug}_$n';
      n++;
    }
    final room = RoomRecord(
      id: id,
      name: trimmed.isEmpty ? 'Room ${_rooms.length + 1}' : trimmed,
      sortOrder: _rooms.length,
    );
    _rooms = [..._rooms, room];
    _selectedRoomId = room.id;
    _markConfigChanged();
    notifyListeners();
    await _persist();
    return room;
  }

  Future<void> renameRoom(String roomId, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return;
    _rooms = _rooms
        .map(
          (r) => r.id == roomId
              ? RoomRecord(id: r.id, name: trimmed, sortOrder: r.sortOrder)
              : r,
        )
        .toList(growable: false);
    _markConfigChanged();
    notifyListeners();
    await _persist();
  }

  Future<void> removeRoom(String roomId) async {
    _rooms = _rooms.where((r) => r.id != roomId).toList(growable: false);
    _devices = _devices
        .where((d) => d.roomId != roomId)
        .toList(growable: false);
    _scenes = _scenes.where((s) => s.roomId != roomId).toList(growable: false);
    if (_selectedRoomId == roomId) {
      _selectedRoomId = _rooms.isNotEmpty ? _rooms.first.id : '';
    }
    _engine.configure(targets: streamTargets);
    _markConfigChanged();
    notifyListeners();
    await _persist();
  }

  /// Ensures at least one room exists (creating a default room if empty).
  Future<RoomRecord> ensureDefaultRoom() async {
    if (_rooms.isNotEmpty) {
      final selected = _rooms.where((r) => r.id == _selectedRoomId);
      return selected.isNotEmpty ? selected.first : _rooms.first;
    }
    return addRoom('General');
  }

  // ---------------------------------------------------------------------------
  // Device CRUD & LAN Scan
  // ---------------------------------------------------------------------------

  Future<void> addDevice(LightDevice device) async {
    var targetRoomId = device.roomId;
    if (!_rooms.any((r) => r.id == targetRoomId)) {
      final room = await ensureDefaultRoom();
      targetRoomId = room.id;
    }
    var id = device.id;
    var n = 2;
    while (_devices.any((d) => d.id == id)) {
      id = '${device.id}_$n';
      n++;
    }
    final normalized = device.copyWith(roomId: targetRoomId);
    final toSave = id == device.id
        ? normalized
        : LightDevice(
            id: id,
            name: normalized.name,
            roomId: normalized.roomId,
            protocol: normalized.protocol,
            host: normalized.host,
            port: normalized.port,
            macAddress: normalized.macAddress,
            mdnsName: normalized.mdnsName,
            capabilities: normalized.capabilities,
            state: normalized.state,
            reachability: normalized.reachability,
            lastRttMs: normalized.lastRttMs,
            lastSeenAt: normalized.lastSeenAt,
            haEntityId: normalized.haEntityId,
            streamingEnabled: normalized.streamingEnabled,
          );

    _devices = [..._devices, toSave];
    _selectedRoomId = toSave.roomId;
    _engine.configure(targets: streamTargets);
    _markConfigChanged();
    notifyListeners();
    await _persist();
  }

  Future<void> updateDevice(LightDevice updated) async {
    final idx = _devices.indexWhere((d) => d.id == updated.id);
    if (idx == -1) return;
    final list = List<LightDevice>.from(_devices);
    list[idx] = updated;
    _devices = list;
    _engine.configure(targets: streamTargets);
    _markConfigChanged();
    notifyListeners();
    await _persist();
  }

  Future<void> removeDevice(String deviceId) async {
    _devices = _devices.where((d) => d.id != deviceId).toList(growable: false);
    _engine.configure(targets: streamTargets);
    _markConfigChanged();
    notifyListeners();
    await _persist();
  }

  /// Moves a device to [targetRoomId] (creating the room isn't needed if it
  /// already exists) and persists immediately.
  Future<void> moveDeviceToRoom(String deviceId, String targetRoomId) async {
    if (!_rooms.any((r) => r.id == targetRoomId)) return;
    _updateDevice(deviceId, (d) => d.copyWith(roomId: targetRoomId));
    _markConfigChanged();
    await _persist();
  }

  /// Turns every device in [roomId] on or off together.
  Future<void> setRoomPower(String roomId, bool on) async {
    final targets = devicesForRoom(roomId);
    for (final d in targets) {
      await _dispatch(d.id, LightCommand(power: on));
    }
  }

  /// Turns every device across all rooms on or off together.
  Future<void> setAllPower(bool on) async {
    for (final d in _devices) {
      await _dispatch(d.id, LightCommand(power: on));
    }
  }

  Future<List<LightDevice>> scanLan({
    void Function(LanScanProgress progress)? onProgress,
  }) async {
    final defaultRoomId = _selectedRoomId.isNotEmpty
        ? _selectedRoomId
        : 'general';
    return _scanner.scan(
      defaultRoomId: defaultRoomId,
      existing: _devices,
      onProgress: onProgress,
    );
  }

  void cancelScan() => _scanner.cancel();

  // ---------------------------------------------------------------------------
  // Device Controls
  // ---------------------------------------------------------------------------

  Future<void> togglePower(String deviceId, bool on) =>
      _dispatch(deviceId, LightCommand(power: on));

  Future<void> setBrightness(String deviceId, int brightness) =>
      _dispatch(deviceId, LightCommand(brightness: brightness.clamp(0, 255)));

  Future<void> setColor(String deviceId, RgbColor color) =>
      _dispatch(deviceId, LightCommand(power: true, color: color));

  /// Returns available hardware effects/scenes for [device].
  ///
  /// - **WiZ:** Instant static catalog (`WizDriver.builtInScenes`).
  /// - **WLED:** Cached list fetched live from `GET /json/effects`.
  Map<int, String> effectsForDevice(LightDevice device) {
    if (device.protocol == LightProtocol.wiz) {
      return WizDriver.builtInScenes;
    }
    return _deviceEffects[device.id] ?? const {};
  }

  bool isLoadingEffects(String deviceId) => _loadingEffects.contains(deviceId);

  Future<void> fetchEffectsForDevice(LightDevice device) async {
    if (device.protocol != LightProtocol.wled) return;
    if (_loadingEffects.contains(device.id)) return;
    final driver = _drivers[LightProtocol.wled];
    if (driver is! WledDriver) return;

    _loadingEffects.add(device.id);
    notifyListeners();
    try {
      final res = await driver.fetchEffects(device);
      if (res.ok && res.value != null) {
        final map = <int, String>{};
        for (var i = 0; i < res.value!.length; i++) {
          map[i] = res.value![i];
        }
        _deviceEffects[device.id] = map;
        _updateDevice(
          device.id,
          (d) => d.copyWith(
            reachability: res.reachability,
            lastRttMs: res.rttMs ?? d.lastRttMs,
            lastSeenAt: DateTime.now(),
          ),
        );
      } else {
        debugPrint(
          '[Lumis] WLED ${device.host} /json/effects failed: ${res.error}',
        );
      }
    } finally {
      _loadingEffects.remove(device.id);
      notifyListeners();
    }
  }

  /// Applies a built-in WLED effect (`fx` ID) or WiZ scene (`sceneId`).
  Future<void> setDeviceEffect(LightDevice device, int effectOrSceneId) {
    if (device.protocol == LightProtocol.wiz) {
      return _dispatch(
        device.id,
        LightCommand(power: true, presetId: effectOrSceneId),
      );
    }
    return _dispatch(
      device.id,
      LightCommand(power: true, effectId: effectOrSceneId),
    );
  }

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

  /// Refreshes live state (power, brightness, color, effect, reachability)
  /// from all registered devices directly over LAN.
  Future<void> probeAllDevices() async {
    if (_probing || _devices.isEmpty) return;
    _probing = true;
    try {
      for (final device in List<LightDevice>.from(_devices)) {
        final driver = _drivers[device.protocol];
        if (driver == null) continue;
        final res = await driver.fetchState(device);
        _updateDevice(
          device.id,
          (d) => d.copyWith(
            state: res.ok && res.value != null ? res.value! : d.state,
            reachability: res.reachability,
            lastRttMs: res.rttMs ?? d.lastRttMs,
            lastSeenAt: res.ok ? DateTime.now() : d.lastSeenAt,
          ),
        );
      }
      await _persist();
    } finally {
      _probing = false;
    }
  }

  void toggleStreamingForDevice(String deviceId, bool enabled) {
    _updateDevice(deviceId, (d) => d.copyWith(streamingEnabled: enabled));
    _engine.configure(targets: streamTargets);
    _markConfigChanged();
    unawaited(_persist());
  }

  void setTargetFps(int fps) {
    _targetFps = fps.clamp(15, 40);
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

  void setGainMode(GainMode mode) {
    _gainMode = mode;
    _engine.configure(gainMode: mode);
    notifyListeners();
  }

  void setManualGain(double gain) {
    _manualGain = gain.clamp(0.2, 4.0);
    _engine.configure(manualGain: _manualGain);
    notifyListeners();
  }

  void setNoiseGate(double gate) {
    _noiseGate = gate.clamp(0.0, 0.35);
    _engine.configure(noiseGate: _noiseGate);
    notifyListeners();
  }

  void setGradientId(String id) {
    _gradientId = id;
    _engine.configure(gradientId: id);
    notifyListeners();
  }

  void setMirror(bool value) {
    _mirror = value;
    _engine.configure(mirror: value);
    notifyListeners();
  }

  void setBlur(double value) {
    _blur = value.clamp(0.0, 3.0);
    _engine.configure(blur: _blur);
    notifyListeners();
  }

  void setDecay(double value) {
    _decay = value.clamp(0.1, 0.96);
    _engine.configure(decay: _decay);
    notifyListeners();
  }

  void setSpeed(double value) {
    _speed = value.clamp(0.2, 3.0);
    _engine.configure(speed: _speed);
    notifyListeners();
  }

  /// Restores all audio/effect tuning controls to their recommended defaults.
  void resetEffectDefaults() {
    _gainMode = GainMode.auto;
    _manualGain = 1.0;
    _noiseGate = 0.05;
    _gradientId = 'blade';
    _mirror = true;
    _blur = 1.6;
    _decay = 0.88;
    _speed = 1.0;
    _targetFps = 30;
    _engine.configure(
      targetFps: _targetFps,
      gainMode: _gainMode,
      manualGain: _manualGain,
      noiseGate: _noiseGate,
      gradientId: _gradientId,
      mirror: _mirror,
      blur: _blur,
      decay: _decay,
      speed: _speed,
    );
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
    if (!result.ok) {
      debugPrint(
        '[Lumis] ${device.protocol.name} ${device.host} command failed: ${result.error}',
      );
    }
    final nextState =
        result.ok && result.value != null ? result.value! : null;
    _updateDevice(
      deviceId,
      (d) => d.copyWith(
        state: nextState ?? d.state,
        reachability: result.reachability,
        lastRttMs: result.rttMs ?? d.lastRttMs,
        lastSeenAt: result.ok ? DateTime.now() : d.lastSeenAt,
      ),
    );
    if (nextState != null) {
      onLocalDeviceStateChanged?.call(deviceId, nextState);
    }
    await _persist();
  }

  /// Applies a live on/off/brightness/color update received from a paired
  /// peer over LAN SSE without echoing back or hitting the light again.
  void applyRemoteDeviceState(Map<String, dynamic> payload) {
    final deviceId = payload['deviceId'] as String?;
    if (deviceId == null || deviceId.isEmpty) return;
    final idx = _devices.indexWhere((d) => d.id == deviceId);
    if (idx == -1) return;
    final current = _devices[idx].state;
    final colorRaw = payload['color'];
    final nextColor = colorRaw is List && colorRaw.length >= 3
        ? RgbColor.fromJson(colorRaw)
        : current.color;
    _updateDevice(
      deviceId,
      (d) => d.copyWith(
        state: d.state.copyWith(
          isOn: payload['isOn'] as bool? ?? current.isOn,
          brightness: (payload['brightness'] as num?)?.toInt().clamp(0, 255) ??
              current.brightness,
          color: nextColor,
          colorTempKelvin: (payload['colorTempKelvin'] as num?)?.toInt() ??
              current.colorTempKelvin,
          updatedAt: DateTime.now(),
        ),
      ),
    );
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

  void _markConfigChanged() {
    if (_suppressConfigBroadcast) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    _configRevisionMs = now > _configRevisionMs ? now : _configRevisionMs + 1;
    onLocalConfigChanged?.call();
  }

  /// Exports the shared config bundle with its monotonic revision timestamp
  /// for automatic paired LAN sync.
  Map<String, dynamic> exportSyncPayload() => {
        'updatedAtMs': _configRevisionMs,
        'json': exportRegistryJson(),
      };

  /// Applies a newer config bundle received from a paired peer over LAN.
  /// Returns `true` if applied, `false` if ignored (stale/invalid).
  Future<bool> applySyncPayload(Map<String, dynamic> payload) async {
    final incomingTs = (payload['updatedAtMs'] as num?)?.toInt() ?? 0;
    final rawJson = payload['json'];
    if (rawJson is! String || rawJson.isEmpty) return false;
    if (incomingTs > 0 && incomingTs <= _configRevisionMs) return false;
    if (incomingTs == 0 && _configRevisionMs > 0) return false;
    _suppressConfigBroadcast = true;
    try {
      final err = await importRegistryJson(rawJson, merge: false);
      if (err != null) return false;
      _configRevisionMs = incomingTs > _configRevisionMs
          ? incomingTs
          : DateTime.now().millisecondsSinceEpoch;
      return true;
    } finally {
      _suppressConfigBroadcast = false;
    }
  }

  Future<void> _persist() => _registry.save(
    RegistrySnapshot(
      rooms: _rooms,
      devices: _devices,
      scenes: _scenes,
      savedAt: DateTime.now(),
    ),
  );

  static String _slugify(String input) => input
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');

  /// Exports the full local-first Lumis state (rooms, devices, scenes, effect
  /// settings, and Monitor Sync config) as pretty-printed JSON.
  String exportRegistryJson({MonitorSyncController? monitorSync}) {
    final snapshot = RegistrySnapshot(
      rooms: _rooms,
      devices: _devices,
      scenes: _scenes,
      savedAt: DateTime.now(),
    );
    final data = snapshot.toJson();
    data['effectSettings'] = {
      'activeEffect': _activeEffect.name,
      'gradientId': _gradientId,
      'mirror': _mirror,
      'blur': _blur,
      'decay': _decay,
      'speed': _speed,
      'targetFps': _targetFps,
      'gainMode': _gainMode.name,
      'manualGain': _manualGain,
      'noiseGate': _noiseGate,
      'effectBrightness': _effectBrightness,
      'effectColor': _effectColor.toList(),
    };
    if (monitorSync != null) {
      data['monitorSync'] = monitorSync.config.toJson();
    }
    return const JsonEncoder.withIndent('  ').convert(data);
  }

  /// Imports a Lumis JSON backup with strict atomic validation.
  ///
  /// When [merge] is `true`, existing rooms/devices/scenes are preserved and
  /// incoming items with matching IDs are updated. When `false`, the current
  /// registry is replaced completely.
  ///
  /// Also validates & restores `effectSettings` and `monitorSync` when present.
  /// If any check fails, the current state and disk files are left untouched
  /// and a human-readable error message is returned (`null` on success).
  Future<String?> importRegistryJson(
    String rawJson, {
    bool merge = false,
    MonitorSyncController? monitorSync,
  }) async {
    if (rawJson.length > 1024 * 1024) {
      return 'Backup is too large (max 1 MB).';
    }

    final Map<String, dynamic> decoded;
    try {
      final parsed = jsonDecode(rawJson);
      if (parsed is! Map<String, dynamic>) {
        return 'Backup must be a JSON object.';
      }
      decoded = parsed;
    } catch (e) {
      return 'Invalid JSON syntax: $e';
    }

    // Schema version check (if provided).
    final version = decoded['schemaVersion'];
    if (version != null && (version is! num || version.toInt() != 1)) {
      return 'Unsupported backup schemaVersion: $version (expected 1).';
    }

    final rawRooms = decoded['rooms'];
    final rawDevices = decoded['devices'];
    final rawScenes = decoded['scenes'];
    if (rawRooms is! List && rawDevices is! List) {
      return 'Not a Lumis backup: missing "rooms" and "devices" arrays.';
    }
    if (rawRooms != null && rawRooms is! List) {
      return 'Invalid "rooms" field: expected an array.';
    }
    if (rawDevices != null && rawDevices is! List) {
      return 'Invalid "devices" field: expected an array.';
    }
    if (rawScenes != null && rawScenes is! List) {
      return 'Invalid "scenes" field: expected an array.';
    }

    final validProtocols = LightProtocol.values.map((p) => p.name).toSet();
    final incomingRooms = <RoomRecord>[];
    final seenRoomIds = <String>{};
    if (rawRooms is List) {
      for (var i = 0; i < rawRooms.length; i++) {
        final item = rawRooms[i];
        if (item is! Map<String, dynamic>) {
          return 'Room #${i + 1} is not an object.';
        }
        final id = item['id'];
        final name = item['name'];
        if (id is! String || id.trim().isEmpty) {
          return 'Room #${i + 1} is missing a valid "id".';
        }
        if (name is! String || name.trim().isEmpty) {
          return 'Room #${i + 1} ("$id") is missing a valid "name".';
        }
        if (!seenRoomIds.add(id)) {
          return 'Duplicate room id "$id".';
        }
        incomingRooms.add(RoomRecord.fromJson(item));
      }
    }

    final allowedRoomIds = <String>{
      if (merge) ..._rooms.map((r) => r.id),
      ...seenRoomIds,
    };

    final incomingDevices = <LightDevice>[];
    final seenDeviceIds = <String>{};
    if (rawDevices is List) {
      for (var i = 0; i < rawDevices.length; i++) {
        final item = rawDevices[i];
        if (item is! Map<String, dynamic>) {
          return 'Device #${i + 1} is not an object.';
        }
        final id = item['id'];
        final name = item['name'];
        final roomId = item['roomId'];
        final host = item['host'];
        final protocol = item['protocol'];
        final port = item['port'];

        if (id is! String || id.trim().isEmpty) {
          return 'Device #${i + 1} is missing a valid "id".';
        }
        if (!seenDeviceIds.add(id)) {
          return 'Duplicate device id "$id".';
        }
        if (name is! String || name.trim().isEmpty) {
          return 'Device "$id" is missing a valid "name".';
        }
        if (roomId is! String || !allowedRoomIds.contains(roomId)) {
          return 'Device "$name" references unknown room "$roomId".';
        }
        if (protocol is! String || !validProtocols.contains(protocol)) {
          return 'Device "$name" has invalid protocol "$protocol".';
        }
        if (host is! String || host.trim().isEmpty) {
          return 'Device "$name" is missing a valid IP/hostname.';
        }
        if (port != null && (port is! num || port < 1 || port > 65535)) {
          return 'Device "$name" has invalid port "$port" (must be 1–65535).';
        }
        final caps = item['capabilities'];
        if (caps is Map<String, dynamic>) {
          final px = caps['pixelCount'];
          if (px != null && (px is! num || px < 1 || px > 5000)) {
            return 'Device "$name" has invalid pixelCount "$px" (must be 1–5000).';
          }
        }
        final state = item['state'];
        if (state is Map<String, dynamic>) {
          final bri = state['brightness'];
          if (bri != null && (bri is! num || bri < 0 || bri > 255)) {
            return 'Device "$name" has invalid brightness "$bri" (must be 0–255).';
          }
        }
        incomingDevices.add(LightDevice.fromJson(item));
      }
    }

    final incomingScenes = <ScenePreset>[];
    if (rawScenes is List) {
      for (var i = 0; i < rawScenes.length; i++) {
        final item = rawScenes[i];
        if (item is! Map<String, dynamic>) {
          return 'Scene #${i + 1} is not an object.';
        }
        final id = item['id'];
        final name = item['name'];
        final roomId = item['roomId'];
        final color = item['color'];
        if (id is! String || id.trim().isEmpty) {
          return 'Scene #${i + 1} is missing a valid "id".';
        }
        if (name is! String || name.trim().isEmpty) {
          return 'Scene #${i + 1} is missing a valid "name".';
        }
        if (roomId is! String || !allowedRoomIds.contains(roomId)) {
          return 'Scene "$name" references unknown room "$roomId".';
        }
        if (color != null &&
            (color is! List ||
                color.length < 3 ||
                color.take(3).any((c) => c is! num || c < 0 || c > 255))) {
          return 'Scene "$name" has invalid RGB color array.';
        }
        incomingScenes.add(ScenePreset.fromJson(item));
      }
    }

    // Validate optional monitorSync section before committing anything.
    ScreenSyncConfig? incomingMonitorSync;
    final rawMonitorSync = decoded['monitorSync'];
    if (rawMonitorSync != null) {
      if (rawMonitorSync is! Map<String, dynamic>) {
        return 'Invalid "monitorSync" field: expected an object.';
      }
      final msFps = rawMonitorSync['fps'];
      if (msFps != null && (msFps is! num || msFps < 5 || msFps > 60)) {
        return 'Invalid monitorSync.fps "$msFps" (must be 5–60).';
      }
      final msTargets = rawMonitorSync['targets'];
      if (msTargets != null && msTargets is! List) {
        return 'Invalid monitorSync.targets: expected an array.';
      }
      if (msTargets is List) {
        for (var i = 0; i < msTargets.length; i++) {
          final t = msTargets[i];
          if (t is! Map<String, dynamic>) {
            return 'monitorSync.targets[${i + 1}] is not an object.';
          }
          final tHost = t['host'];
          if (tHost is! String || tHost.trim().isEmpty) {
            return 'monitorSync.targets[${i + 1}] is missing a valid host.';
          }
          final tProto = t['protocol'];
          if (tProto != null &&
              (tProto is! String || !validProtocols.contains(tProto))) {
            return 'monitorSync.targets[${i + 1}] has invalid protocol "$tProto".';
          }
        }
      }
      incomingMonitorSync = ScreenSyncConfig.fromJson(rawMonitorSync);
    }

    // Validate optional effectSettings section before committing anything.
    final rawEffects = decoded['effectSettings'];
    Map<String, dynamic>? incomingEffects;
    if (rawEffects != null) {
      if (rawEffects is! Map<String, dynamic>) {
        return 'Invalid "effectSettings" field: expected an object.';
      }
      final eMode = rawEffects['activeEffect'];
      if (eMode != null &&
          !EffectMode.values.any((m) => m.name == eMode.toString())) {
        return 'Invalid effectSettings.activeEffect "$eMode".';
      }
      final eGain = rawEffects['gainMode'];
      if (eGain != null &&
          !GainMode.values.any((m) => m.name == eGain.toString())) {
        return 'Invalid effectSettings.gainMode "$eGain".';
      }
      incomingEffects = rawEffects;
    }

    // All validation passed — commit atomically.
    if (merge) {
      final roomMap = {for (final r in _rooms) r.id: r};
      for (final r in incomingRooms) {
        roomMap[r.id] = r;
      }
      final deviceMap = {for (final d in _devices) d.id: d};
      for (final d in incomingDevices) {
        deviceMap[d.id] = d;
      }
      final sceneMap = {for (final s in _scenes) s.id: s};
      for (final s in incomingScenes) {
        sceneMap[s.id] = s;
      }
      _rooms = roomMap.values.toList()
        ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
      _devices = deviceMap.values.toList();
      _scenes = sceneMap.values.toList();
    } else {
      _rooms = incomingRooms
        ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
      _devices = incomingDevices;
      _scenes = incomingScenes;
    }

    if (incomingEffects != null) {
      final modeName = incomingEffects['activeEffect'];
      if (modeName is String) {
        _activeEffect = EffectMode.fromName(
          modeName,
          fallback: _activeEffect,
        );
      }
      if (incomingEffects['gradientId'] is String) {
        _gradientId = incomingEffects['gradientId'] as String;
      }
      if (incomingEffects['mirror'] is bool) {
        _mirror = incomingEffects['mirror'] as bool;
      }
      if (incomingEffects['blur'] is num) {
        _blur = (incomingEffects['blur'] as num).toDouble().clamp(0.0, 3.0);
      }
      if (incomingEffects['decay'] is num) {
        _decay = (incomingEffects['decay'] as num).toDouble().clamp(0.1, 0.96);
      }
      if (incomingEffects['speed'] is num) {
        _speed = (incomingEffects['speed'] as num).toDouble().clamp(0.2, 3.0);
      }
      if (incomingEffects['targetFps'] is num) {
        _targetFps = (incomingEffects['targetFps'] as num).toInt().clamp(15, 40);
      }
      final gm = incomingEffects['gainMode'];
      if (gm is String) {
        _gainMode = GainMode.values.firstWhere(
          (m) => m.name == gm,
          orElse: () => _gainMode,
        );
      }
      if (incomingEffects['manualGain'] is num) {
        _manualGain =
            (incomingEffects['manualGain'] as num).toDouble().clamp(0.2, 4.0);
      }
      if (incomingEffects['noiseGate'] is num) {
        _noiseGate =
            (incomingEffects['noiseGate'] as num).toDouble().clamp(0.0, 0.35);
      }
      if (incomingEffects['effectBrightness'] is num) {
        _effectBrightness =
            (incomingEffects['effectBrightness'] as num).toInt().clamp(0, 255);
      }
      if (incomingEffects['effectColor'] is List &&
          (incomingEffects['effectColor'] as List).length >= 3) {
        _effectColor = RgbColor.fromJson(
          incomingEffects['effectColor'] as List,
        );
      }
    }

    if (_rooms.isEmpty) {
      _selectedRoomId = '';
    } else if (!_rooms.any((r) => r.id == _selectedRoomId)) {
      _selectedRoomId = _rooms.first.id;
    }

    _engine.configure(
      targets: streamTargets,
      effectMode: _activeEffect,
      gradientId: _gradientId,
      mirror: _mirror,
      blur: _blur,
      decay: _decay,
      speed: _speed,
      targetFps: _targetFps,
      gainMode: _gainMode,
      manualGain: _manualGain,
      noiseGate: _noiseGate,
      brightness: _effectBrightness,
      primaryColor: _effectColor,
    );
    notifyListeners();
    await _persist();

    if (incomingMonitorSync != null && monitorSync != null) {
      await monitorSync.updateConfig(incomingMonitorSync);
    }
    return null;
  }

  @override
  Future<void> dispose() async {
    _scanner.cancel();
    for (final driver in _drivers.values.toSet()) {
      await driver.dispose();
    }
    super.dispose();
  }
}
