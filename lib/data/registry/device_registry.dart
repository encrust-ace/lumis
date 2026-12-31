import 'dart:convert';
import 'dart:io';

import '../../core/models/device.dart';

/// Immutable snapshot of the local-first lighting inventory.
class RegistrySnapshot {
  const RegistrySnapshot({
    required this.devices,
    this.schemaVersion = 1,
    this.savedAt,
  });

  final int schemaVersion;
  final List<LightDevice> devices;
  final DateTime? savedAt;

  factory RegistrySnapshot.empty() => const RegistrySnapshot(devices: []);

  RegistrySnapshot copyWith({
    List<LightDevice>? devices,
    DateTime? savedAt,
  }) =>
      RegistrySnapshot(
        schemaVersion: schemaVersion,
        devices: devices ?? this.devices,
        savedAt: savedAt ?? this.savedAt,
      );

  Map<String, dynamic> toJson() => {
        'schemaVersion': schemaVersion,
        'savedAt': (savedAt ?? DateTime.now()).toIso8601String(),
        'devices': devices.map((d) => d.toJson()).toList(),
      };

  factory RegistrySnapshot.fromJson(Map<String, dynamic> json) =>
      RegistrySnapshot(
        schemaVersion: (json['schemaVersion'] as num?)?.toInt() ?? 1,
        savedAt: json['savedAt'] is String
            ? DateTime.tryParse(json['savedAt'] as String)
            : null,
        devices: (json['devices'] as List? ?? const [])
            .map((e) => LightDevice.fromJson(e as Map<String, dynamic>))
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
