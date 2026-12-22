import 'color.dart';

/// Supported direct LAN lighting protocols.
enum LightProtocol {
  wled,
  wiz,
  esphome,
  mock;

  static LightProtocol fromName(String raw) => LightProtocol.values.firstWhere(
        (p) => p.name == raw,
        orElse: () => LightProtocol.mock,
      );
}

/// Reachability indicator shown per device for offline fallback visibility.
enum ReachabilityStatus {
  unknown,
  reachable,
  lanOnly,
  timeout,
  offline;

  static ReachabilityStatus fromName(String raw) =>
      ReachabilityStatus.values.firstWhere(
        (s) => s.name == raw,
        orElse: () => ReachabilityStatus.unknown,
      );
}

/// Hardware/protocol capabilities advertised or configured per device.
class DeviceCapabilities {
  const DeviceCapabilities({
    this.supportsRgb = true,
    this.supportsCct = false,
    this.supportsBrightness = true,
    this.supportsEffects = false,
    this.supportsDdp = false,
    this.pixelCount = 1,
    this.minKelvin = 2200,
    this.maxKelvin = 6500,
  });

  final bool supportsRgb;
  final bool supportsCct;
  final bool supportsBrightness;
  final bool supportsEffects;
  final bool supportsDdp;
  final int pixelCount;
  final int minKelvin;
  final int maxKelvin;

  Map<String, dynamic> toJson() => {
        'supportsRgb': supportsRgb,
        'supportsCct': supportsCct,
        'supportsBrightness': supportsBrightness,
        'supportsEffects': supportsEffects,
        'supportsDdp': supportsDdp,
        'pixelCount': pixelCount,
        'minKelvin': minKelvin,
        'maxKelvin': maxKelvin,
      };

  factory DeviceCapabilities.fromJson(Map<String, dynamic> json) =>
      DeviceCapabilities(
        supportsRgb: json['supportsRgb'] as bool? ?? true,
        supportsCct: json['supportsCct'] as bool? ?? false,
        supportsBrightness: json['supportsBrightness'] as bool? ?? true,
        supportsEffects: json['supportsEffects'] as bool? ?? false,
        supportsDdp: json['supportsDdp'] as bool? ?? false,
        pixelCount: (json['pixelCount'] as num?)?.toInt() ?? 1,
        minKelvin: (json['minKelvin'] as num?)?.toInt() ?? 2200,
        maxKelvin: (json['maxKelvin'] as num?)?.toInt() ?? 6500,
      );
}

/// Last-known device lighting state persisted locally.
class LightState {
  const LightState({
    this.isOn = false,
    this.brightness = 200,
    this.color = RgbColor.warmWhite,
    this.colorTempKelvin = 3000,
    this.presetId,
    this.effectId,
    this.updatedAt,
  }) : assert(brightness >= 0 && brightness <= 255);

  final bool isOn;

  /// Normalized 0..255 brightness (matches WLED `bri` and maps to WiZ 10..100).
  final int brightness;
  final RgbColor color;
  final int colorTempKelvin;
  final int? presetId;
  final int? effectId;
  final DateTime? updatedAt;

  LightState copyWith({
    bool? isOn,
    int? brightness,
    RgbColor? color,
    int? colorTempKelvin,
    int? presetId,
    int? effectId,
    DateTime? updatedAt,
  }) =>
      LightState(
        isOn: isOn ?? this.isOn,
        brightness: (brightness ?? this.brightness).clamp(0, 255),
        color: color ?? this.color,
        colorTempKelvin: colorTempKelvin ?? this.colorTempKelvin,
        presetId: presetId ?? this.presetId,
        effectId: effectId ?? this.effectId,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  Map<String, dynamic> toJson() => {
        'isOn': isOn,
        'brightness': brightness,
        'color': color.toList(),
        'colorTempKelvin': colorTempKelvin,
        'presetId': presetId,
        'effectId': effectId,
        'updatedAt': updatedAt?.toIso8601String(),
      };

  factory LightState.fromJson(Map<String, dynamic> json) => LightState(
        isOn: json['isOn'] as bool? ?? false,
        brightness: (json['brightness'] as num?)?.toInt().clamp(0, 255) ?? 200,
        color: json['color'] is List
            ? RgbColor.fromJson(json['color'] as List)
            : RgbColor.warmWhite,
        colorTempKelvin: (json['colorTempKelvin'] as num?)?.toInt() ?? 3000,
        presetId: (json['presetId'] as num?)?.toInt(),
        effectId: (json['effectId'] as num?)?.toInt(),
        updatedAt: json['updatedAt'] is String
            ? DateTime.tryParse(json['updatedAt'] as String)
            : null,
      );
}

/// Room grouping persisted in the local registry.
class RoomRecord {
  const RoomRecord({
    required this.id,
    required this.name,
    this.sortOrder = 0,
  });

  final String id;
  final String name;
  final int sortOrder;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'sortOrder': sortOrder,
      };

  factory RoomRecord.fromJson(Map<String, dynamic> json) => RoomRecord(
        id: json['id'] as String,
        name: json['name'] as String,
        sortOrder: (json['sortOrder'] as num?)?.toInt() ?? 0,
      );
}

/// A physical or mock lighting device in the local-first registry.
class LightDevice {
  const LightDevice({
    required this.id,
    required this.name,
    required this.roomId,
    required this.protocol,
    required this.host,
    this.port,
    this.macAddress,
    this.mdnsName,
    this.capabilities = const DeviceCapabilities(),
    this.state = const LightState(),
    this.reachability = ReachabilityStatus.unknown,
    this.lastRttMs,
    this.lastSeenAt,
    this.haEntityId,
    this.streamingEnabled = false,
  });

  final String id;
  final String name;
  final String roomId;
  final LightProtocol protocol;
  final String host;
  final int? port;
  final String? macAddress;
  final String? mdnsName;
  final DeviceCapabilities capabilities;
  final LightState state;
  final ReachabilityStatus reachability;
  final int? lastRttMs;
  final DateTime? lastSeenAt;

  /// Optional Home Assistant entity mapping for best-effort state import/export.
  final String? haEntityId;

  /// Whether this device participates in real-time UDP/DDP streaming.
  final bool streamingEnabled;

  int get effectivePort =>
      port ??
      switch (protocol) {
        LightProtocol.wled => 80,
        LightProtocol.wiz => 38899,
        LightProtocol.esphome => 80,
        LightProtocol.mock => 0,
      };

  int get ddpPort => 4048;

  LightDevice copyWith({
    String? name,
    String? roomId,
    LightProtocol? protocol,
    String? host,
    int? port,
    String? macAddress,
    String? mdnsName,
    DeviceCapabilities? capabilities,
    LightState? state,
    ReachabilityStatus? reachability,
    int? lastRttMs,
    DateTime? lastSeenAt,
    String? haEntityId,
    bool? streamingEnabled,
  }) =>
      LightDevice(
        id: id,
        name: name ?? this.name,
        roomId: roomId ?? this.roomId,
        protocol: protocol ?? this.protocol,
        host: host ?? this.host,
        port: port ?? this.port,
        macAddress: macAddress ?? this.macAddress,
        mdnsName: mdnsName ?? this.mdnsName,
        capabilities: capabilities ?? this.capabilities,
        state: state ?? this.state,
        reachability: reachability ?? this.reachability,
        lastRttMs: lastRttMs ?? this.lastRttMs,
        lastSeenAt: lastSeenAt ?? this.lastSeenAt,
        haEntityId: haEntityId ?? this.haEntityId,
        streamingEnabled: streamingEnabled ?? this.streamingEnabled,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'roomId': roomId,
        'protocol': protocol.name,
        'host': host,
        'port': port,
        'macAddress': macAddress,
        'mdnsName': mdnsName,
        'capabilities': capabilities.toJson(),
        'state': state.toJson(),
        'reachability': reachability.name,
        'lastRttMs': lastRttMs,
        'lastSeenAt': lastSeenAt?.toIso8601String(),
        'haEntityId': haEntityId,
        'streamingEnabled': streamingEnabled,
      };

  factory LightDevice.fromJson(Map<String, dynamic> json) => LightDevice(
        id: json['id'] as String,
        name: json['name'] as String,
        roomId: json['roomId'] as String,
        protocol: LightProtocol.fromName(json['protocol'] as String? ?? 'mock'),
        host: json['host'] as String? ?? '127.0.0.1',
        port: (json['port'] as num?)?.toInt(),
        macAddress: json['macAddress'] as String?,
        mdnsName: json['mdnsName'] as String?,
        capabilities: json['capabilities'] is Map<String, dynamic>
            ? DeviceCapabilities.fromJson(
                json['capabilities'] as Map<String, dynamic>,
              )
            : const DeviceCapabilities(),
        state: json['state'] is Map<String, dynamic>
            ? LightState.fromJson(json['state'] as Map<String, dynamic>)
            : const LightState(),
        reachability: ReachabilityStatus.fromName(
          json['reachability'] as String? ?? 'unknown',
        ),
        lastRttMs: (json['lastRttMs'] as num?)?.toInt(),
        lastSeenAt: json['lastSeenAt'] is String
            ? DateTime.tryParse(json['lastSeenAt'] as String)
            : null,
        haEntityId: json['haEntityId'] as String?,
        streamingEnabled: json['streamingEnabled'] as bool? ?? false,
      );
}
