import 'color.dart';

/// Supported direct LAN lighting protocols.
enum LightProtocol {
  wled,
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

/// Real-time UDP streaming protocol supported by Lumis targets.
enum StreamProtocol {
  ddp('DDP', 4048),
  wledUdp('DRGB', 21324),
  e131('E1.31', 5568);

  const StreamProtocol(this.label, this.defaultPort);
  final String label;
  final int defaultPort;

  static StreamProtocol fromName(String? raw) => StreamProtocol.values.firstWhere(
        (e) => e.name == raw,
        orElse: () => StreamProtocol.ddp,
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
    this.streamProtocol = StreamProtocol.ddp,
    this.e131Universe = 1,
    this.pixelCount = 1,
    this.minKelvin = 2200,
    this.maxKelvin = 6500,
  });

  final bool supportsRgb;
  final bool supportsCct;
  final bool supportsBrightness;
  final bool supportsEffects;
  final bool supportsDdp;
  final StreamProtocol streamProtocol;
  final int e131Universe;
  final int pixelCount;
  final int minKelvin;
  final int maxKelvin;

  Map<String, dynamic> toJson() => {
        'supportsRgb': supportsRgb,
        'supportsCct': supportsCct,
        'supportsBrightness': supportsBrightness,
        'supportsEffects': supportsEffects,
        'supportsDdp': supportsDdp,
        if (streamProtocol != StreamProtocol.ddp)
          'streamProtocol': streamProtocol.name,
        if (streamProtocol == StreamProtocol.e131) 'e131Universe': e131Universe,
        'pixelCount': pixelCount,
        'minKelvin': minKelvin,
        'maxKelvin': maxKelvin,
      };

  factory DeviceCapabilities.fromJson(Map<String, dynamic> json) {
    final proto = json['streamProtocol'] is String
        ? StreamProtocol.fromName(json['streamProtocol'] as String)
        : ((json['useWledUdp'] as bool? ?? false)
            ? StreamProtocol.wledUdp
            : StreamProtocol.ddp);
    return DeviceCapabilities(
      supportsRgb: json['supportsRgb'] as bool? ?? true,
      supportsCct: json['supportsCct'] as bool? ?? false,
      supportsBrightness: json['supportsBrightness'] as bool? ?? true,
      supportsEffects: json['supportsEffects'] as bool? ?? false,
      supportsDdp: json['supportsDdp'] as bool? ?? false,
      streamProtocol: proto,
      e131Universe:
          ((json['e131Universe'] as num?)?.toInt() ?? 1).clamp(1, 63999),
      pixelCount: (json['pixelCount'] as num?)?.toInt() ?? 1,
      minKelvin: (json['minKelvin'] as num?)?.toInt() ?? 2200,
      maxKelvin: (json['maxKelvin'] as num?)?.toInt() ?? 6500,
    );
  }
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

  /// Normalized 0..255 brightness (matches WLED `bri`).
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

/// A physical or mock lighting device in the local-first registry.
class LightDevice {
  const LightDevice({
    required this.id,
    required this.name,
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
        LightProtocol.esphome => 80,
        LightProtocol.mock => 0,
      };

  int get ddpPort => capabilities.streamProtocol.defaultPort;

  LightDevice copyWith({
    String? name,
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
