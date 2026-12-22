import 'dart:convert';
import 'dart:io';

import '../../core/models/device.dart';
import '../../core/models/scene.dart';

/// Immutable snapshot of the local-first lighting inventory.
class RegistrySnapshot {
  const RegistrySnapshot({
    required this.rooms,
    required this.devices,
    required this.scenes,
    this.schemaVersion = 1,
    this.savedAt,
  });

  final int schemaVersion;
  final List<RoomRecord> rooms;
  final List<LightDevice> devices;
  final List<ScenePreset> scenes;
  final DateTime? savedAt;

  factory RegistrySnapshot.empty() => const RegistrySnapshot(
        rooms: [],
        devices: [],
        scenes: [],
      );

  RegistrySnapshot copyWith({
    List<RoomRecord>? rooms,
    List<LightDevice>? devices,
    List<ScenePreset>? scenes,
    DateTime? savedAt,
  }) =>
      RegistrySnapshot(
        schemaVersion: schemaVersion,
        rooms: rooms ?? this.rooms,
        devices: devices ?? this.devices,
        scenes: scenes ?? this.scenes,
        savedAt: savedAt ?? this.savedAt,
      );

  Map<String, dynamic> toJson() => {
        'schemaVersion': schemaVersion,
        'savedAt': (savedAt ?? DateTime.now()).toIso8601String(),
        'rooms': rooms.map((r) => r.toJson()).toList(),
        'devices': devices.map((d) => d.toJson()).toList(),
        'scenes': scenes.map((s) => s.toJson()).toList(),
      };

  factory RegistrySnapshot.fromJson(Map<String, dynamic> json) =>
      RegistrySnapshot(
        schemaVersion: (json['schemaVersion'] as num?)?.toInt() ?? 1,
        savedAt: json['savedAt'] is String
            ? DateTime.tryParse(json['savedAt'] as String)
            : null,
        rooms: (json['rooms'] as List? ?? const [])
            .map((e) => RoomRecord.fromJson(e as Map<String, dynamic>))
            .toList(),
        devices: (json['devices'] as List? ?? const [])
            .map((e) => LightDevice.fromJson(e as Map<String, dynamic>))
            .toList(),
        scenes: (json['scenes'] as List? ?? const [])
            .map((e) => ScenePreset.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

/// Abstract local-first persistence contract.
///
/// Backed by [JsonFileDeviceRegistry] out-of-the-box with zero external
/// dependencies, or easily swapped with a SQLite implementation matching
/// `lib/data/registry/schema.sql`.
abstract class DeviceRegistryStore {
  Future<RegistrySnapshot?> load();
  Future<void> save(RegistrySnapshot snapshot);
}

/// In-memory registry store used in tests and previews.
class InMemoryDeviceRegistry implements DeviceRegistryStore {
  InMemoryDeviceRegistry([RegistrySnapshot? initial]) : _snapshot = initial;

  RegistrySnapshot? _snapshot;

  @override
  Future<RegistrySnapshot?> load() async => _snapshot;

  @override
  Future<void> save(RegistrySnapshot snapshot) async {
    _snapshot = snapshot.copyWith(savedAt: DateTime.now());
  }
}

/// Atomic local JSON-file registry store.
/// Writes to a `.tmp` sibling and renames so crashes never corrupt inventory.
class JsonFileDeviceRegistry implements DeviceRegistryStore {
  JsonFileDeviceRegistry(this.file);

  final File file;

  @override
  Future<RegistrySnapshot?> load() async {
    if (!await file.exists()) return null;
    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return null;
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return RegistrySnapshot.fromJson(json);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(RegistrySnapshot snapshot) async {
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    final encoded = const JsonEncoder.withIndent('  ').convert(
      snapshot.copyWith(savedAt: DateTime.now()).toJson(),
    );
    await tmp.writeAsString(encoded, flush: true);
    await tmp.rename(file.path);
  }
}
