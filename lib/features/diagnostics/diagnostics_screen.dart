import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/engine/engine_protocol.dart';
import '../../core/haptics/lumis_haptics.dart';
import '../../core/models/device.dart';
import '../effects/monitor_sync_controller.dart';
import '../lights/device_dialogs.dart';
import '../lights/lights_controller.dart';

class DiagnosticsScreen extends StatelessWidget {
  const DiagnosticsScreen({
    super.key,
    required this.controller,
    this.monitorSync,
  });

  final RoomController controller;
  final MonitorSyncController? monitorSync;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<EngineTelemetry>(
      valueListenable: controller.engine.telemetry,
      builder: (context, telemetry, _) {
        final devices = controller.devices;
        final onlineCount = devices
            .where(
              (d) =>
                  d.reachability == ReachabilityStatus.reachable ||
                  d.reachability == ReachabilityStatus.lanOnly,
            )
            .length;
        final offlineCount = devices
            .where(
              (d) =>
                  d.reachability == ReachabilityStatus.offline ||
                  d.reachability == ReachabilityStatus.timeout,
            )
            .length;
        final onCount = devices.where((d) => d.state.isOn).length;

        return RefreshIndicator(
          onRefresh: controller.probeAllDevices,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 28),
          children: [
            // 1. Offline fallback master controls (when HA is down, this is gold)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          'QUICK ACTIONS',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: Theme.of(context).colorScheme.onSurfaceVariant,
                                letterSpacing: 1.2,
                              ),
                        ),
                        const Spacer(),
                        Text(
                          '$onCount/${devices.length} on',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.tonalIcon(
                            onPressed: devices.isEmpty
                                ? null
                                : () async {
                                    LumisHaptics.toggle();
                                    for (final r in controller.rooms) {
                                      await controller.setRoomPower(r.id, true);
                                    }
                                  },
                            icon: const Icon(Icons.lightbulb, size: 16),
                            label: const Text('All On'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: devices.isEmpty
                                ? null
                                : () async {
                                    LumisHaptics.toggle();
                                    await controller.engine.stop();
                                    for (final r in controller.rooms) {
                                      await controller.setRoomPower(
                                        r.id,
                                        false,
                                      );
                                    }
                                  },
                            icon: const Icon(
                              Icons.power_settings_new,
                              size: 16,
                            ),
                            label: const Text('All Off'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () {
                              LumisHaptics.tick();
                              controller.engine.rebindUdpSocket();
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('UDP/DDP socket refreshed'),
                                  duration: Duration(seconds: 2),
                                ),
                              );
                            },
                            icon: const Icon(Icons.sync_alt, size: 16),
                            label: const Text('Refresh UDP'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () {
                              LumisHaptics.tick();
                              showScanLanDialog(
                                context,
                                controller: controller,
                              );
                            },
                            icon: const Icon(Icons.wifi_find, size: 16),
                            label: const Text('Scan LAN'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),

            // 2. Live streaming telemetry (compact 4-tile grid)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: telemetry.running
                                ? LumisTheme.okGreen
                                : Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          telemetry.running
                              ? 'STREAMING LIVE'
                              : 'ENGINE IDLE',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: telemetry.running
                                    ? LumisTheme.okGreen
                                    : Theme.of(context).colorScheme.onSurfaceVariant,
                                letterSpacing: 1.2,
                              ),
                        ),
                        const Spacer(),
                        Text(
                          telemetry.nativeDspLoaded
                              ? 'Rust FFI'
                              : 'Dart Isolate',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: _MetricBox(
                            label: 'FPS',
                            value: telemetry.actualFps.toStringAsFixed(1),
                            sub: 'Target ${telemetry.targetFps}',
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _MetricBox(
                            label: 'PKT / SEC',
                            value:
                                telemetry.packetsPerSecond.toStringAsFixed(0),
                            sub: '${telemetry.totalPacketsSent} total',
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: _MetricBox(
                            label: 'DROPPED',
                            value: '${telemetry.droppedFrames}',
                            sub: 'Frames skipped',
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _MetricBox(
                            label: 'TARGETS',
                            value: '${telemetry.targetCount}',
                            sub: 'DDP strips active',
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),

            // 3. Device health & quick edit
            Card(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 4,
                      children: [
                        Text(
                          'DEVICES ($onlineCount up · $offlineCount down)',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: Theme.of(context).colorScheme.onSurfaceVariant,
                                letterSpacing: 1.2,
                              ),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TextButton.icon(
                              onPressed: () {
                                LumisHaptics.tick();
                                showScanLanDialog(
                                  context,
                                  controller: controller,
                                );
                              },
                              icon: const Icon(Icons.wifi_find, size: 16),
                              label: const Text('Scan'),
                            ),
                            TextButton.icon(
                              onPressed: () {
                                LumisHaptics.tick();
                                showDeviceEditorDialog(
                                  context,
                                  controller: controller,
                                );
                              },
                              icon: const Icon(Icons.add, size: 16),
                              label: const Text('Add'),
                            ),
                            IconButton(
                              tooltip: 'Probe all',
                              onPressed: devices.isEmpty
                                  ? null
                                  : () {
                                      LumisHaptics.tick();
                                      controller.probeAllDevices();
                                    },
                              icon: const Icon(Icons.radar, size: 18),
                            ),
                          ],
                        ),
                      ],
                    ),
                    if (devices.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(
                          'No devices registered yet. Tap Scan LAN or Add to configure a strip for Effects & Monitor Sync.',
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                            fontSize: 13,
                          ),
                        ),
                      )
                    else
                      for (final d in devices) ...[
                        const Divider(height: 1),
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: Text(
                            d.name,
                            style: const TextStyle(fontWeight: FontWeight.w500),
                          ),
                          subtitle: Text(
                            '${d.protocol.name.toUpperCase()} · ${d.host}:${d.effectivePort}'
                            '${d.capabilities.supportsDdp ? ' · ${d.capabilities.pixelCount}px DDP' : ''}',
                            style: const TextStyle(fontSize: 12),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ReachabilityBadge(
                                status: d.reachability,
                                rttMs: d.lastRttMs,
                              ),
                              IconButton(
                                tooltip: 'Delete ${d.name}',
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(Icons.delete_outline, size: 18),
                                onPressed: () async {
                                  final confirmed = await showDialog<bool>(
                                    context: context,
                                    builder: (ctx) => AlertDialog(
                                      title: Text('Remove "${d.name}"?'),
                                      content: const Text(
                                        'This removes the device from Lumis on this network.',
                                      ),
                                      actions: [
                                        TextButton(
                                          onPressed: () =>
                                              Navigator.pop(ctx, false),
                                          child: const Text('Cancel'),
                                        ),
                                        FilledButton(
                                          onPressed: () =>
                                              Navigator.pop(ctx, true),
                                          child: const Text('Remove'),
                                        ),
                                      ],
                                    ),
                                  );
                                  if (confirmed == true) {
                                    LumisHaptics.confirm();
                                    await controller.removeDevice(d.id);
                                  }
                                },
                              ),
                            ],
                          ),
                          onTap: () => showDeviceEditorDialog(
                            context,
                            controller: controller,
                            existing: d,
                          ),
                        ),
                      ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),

            // 4. Backup & Restore (JSON export / import)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'BACKUP & SHARE',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        letterSpacing: 1.2,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Export your devices, effects, and Monitor Sync settings as JSON to restore on another device.',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () {
                              LumisHaptics.tick();
                              _showExportDialog(
                                context,
                                controller,
                                monitorSync: monitorSync,
                              );
                            },
                            icon: const Icon(Icons.upload_file, size: 16),
                            label: const Text('Export JSON'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () {
                              LumisHaptics.tick();
                              _showImportDialog(
                                context,
                                controller,
                                monitorSync: monitorSync,
                              );
                            },
                            icon: const Icon(Icons.download, size: 16),
                            label: const Text('Import JSON'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),

            // 5. Local-first / HA fallback status
            Card(
              child: ListTile(
                dense: true,
                leading: Icon(
                  controller.haReachable ? Icons.sync : Icons.lan_outlined,
                  color: controller.haReachable
                      ? LumisTheme.okGreen
                      : Theme.of(context).colorScheme.primary,
                ),
                title: Text(
                  controller.haReachable
                      ? 'Home Assistant reachable (optional sync)'
                      : 'Local LAN mode (offline-first)',
                ),
                subtitle: Text(
                  '${devices.length} devices stored locally',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ),
          ],
          ),
        );
      },
    );
  }
}

class _MetricBox extends StatelessWidget {
  const _MetricBox({
    required this.label,
    required this.value,
    required this.sub,
  });

  final String label;
  final String value;
  final String sub;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontSize: 10,
              letterSpacing: 1.0,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: Theme.of(context)
                .textTheme
                .titleLarge
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
          Text(
            sub,
            style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 11),
          ),
        ],
      ),
    );
  }
}

Future<void> _showExportDialog(
  BuildContext context,
  RoomController controller, {
  MonitorSyncController? monitorSync,
}) async {
  final json = controller.exportRegistryJson(monitorSync: monitorSync);
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 24),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      title: const Text('Export Backup JSON'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Save this backup as a .json file or copy it to share with another device.',
              style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12),
            ),
            const SizedBox(height: 10),
            Container(
              constraints: const BoxConstraints(maxHeight: 240),
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerLowest,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
              ),
              child: SingleChildScrollView(
                child: SelectableText(
                  json,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: () async {
            LumisHaptics.confirm();
            await Clipboard.setData(ClipboardData(text: json));
            if (ctx.mounted) {
              ScaffoldMessenger.of(ctx).showSnackBar(
                const SnackBar(
                  content: Text('Backup JSON copied to clipboard'),
                  duration: Duration(seconds: 2),
                ),
              );
            }
          },
          icon: const Icon(Icons.copy, size: 16),
          label: const Text('Copy'),
        ),
        TextButton.icon(
          onPressed: () async {
            try {
              const ch = MethodChannel('uk.encrustace.lumis/storage');
              final ok = await ch.invokeMethod<bool>('saveFile', {
                    'fileName': 'lumis-backup.json',
                    'content': json,
                  }) ??
                  false;
              if (ok && ctx.mounted) {
                LumisHaptics.confirm();
                final messenger = ScaffoldMessenger.of(context);
                Navigator.pop(ctx);
                messenger.showSnackBar(
                  const SnackBar(
                    content: Text('Backup saved as lumis-backup.json'),
                    duration: Duration(seconds: 2),
                  ),
                );
              }
            } catch (_) {
              if (ctx.mounted) {
                ScaffoldMessenger.of(ctx).showSnackBar(
                  const SnackBar(
                    content: Text('Could not save backup file.'),
                    duration: Duration(seconds: 2),
                  ),
                );
              }
            }
          },
          icon: const Icon(Icons.download_outlined, size: 16),
          label: const Text('Save file'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Done'),
        ),
      ],
    ),
  );
}

Future<void> _showImportDialog(
  BuildContext context,
  RoomController controller, {
  MonitorSyncController? monitorSync,
}) async {
  final imported = await showDialog<bool>(
    context: context,
    builder: (_) => _ImportBackupDialog(
      controller: controller,
      monitorSync: monitorSync,
    ),
  );
  if (imported == true && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Imported ${controller.devices.length} devices',
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }
}

class _ImportBackupDialog extends StatefulWidget {
  const _ImportBackupDialog({required this.controller, this.monitorSync});

  final RoomController controller;
  final MonitorSyncController? monitorSync;

  @override
  State<_ImportBackupDialog> createState() => _ImportBackupDialogState();
}

class _ImportBackupDialogState extends State<_ImportBackupDialog> {
  final TextEditingController _textCtrl = TextEditingController();
  bool _merge = true;
  String? _error;

  @override
  void dispose() {
    _textCtrl.dispose();
    super.dispose();
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (data?.text != null && mounted) {
      setState(() {
        _textCtrl.text = data!.text!;
        _error = null;
      });
    }
  }

  Future<void> _pickJsonFile() async {
    try {
      const ch = MethodChannel('uk.encrustace.lumis/storage');
      final picked = await ch.invokeMapMethod<String, dynamic>('pickFile');
      final path = picked?['path'] as String?;
      if (path == null || path.isEmpty) return;
      final file = File(path);
      final text = await file.readAsString();
      if (mounted) {
        setState(() {
          _textCtrl.text = text;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Could not read file: $e');
      }
    }
  }

  Future<void> _import() async {
    final raw = _textCtrl.text.trim();
    if (raw.isEmpty) {
      setState(() => _error = 'Paste backup JSON first.');
      return;
    }
    final err = await widget.controller.importRegistryJson(
      raw,
      merge: _merge,
      monitorSync: widget.monitorSync,
    );
    if (!mounted) return;
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    LumisHaptics.confirm();
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 24),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      title: const Text('Import Backup JSON'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: true,
                      label: Text('Merge', maxLines: 1, softWrap: false),
                    ),
                    ButtonSegment(
                      value: false,
                      label: Text('Replace all', maxLines: 1, softWrap: false),
                    ),
                  ],
                  selected: {_merge},
                  onSelectionChanged: (sel) {
                    LumisHaptics.tick();
                    setState(() => _merge = sel.first);
                  },
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _merge
                    ? 'Keeps existing devices and adds/updates imported ones.'
                    : 'Replaces your entire local registry with this backup.',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  TextButton.icon(
                    onPressed: _pickJsonFile,
                    icon: const Icon(Icons.folder_open_outlined, size: 16),
                    label: const Text('Choose file'),
                  ),
                  TextButton.icon(
                    onPressed: _pasteFromClipboard,
                    icon: const Icon(Icons.paste, size: 16),
                    label: const Text('Paste'),
                  ),
                ],
              ),
              TextField(
                controller: _textCtrl,
                minLines: 4,
                maxLines: 8,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                decoration: const InputDecoration(
                  hintText: '{"devices": [...], "effectSettings": {...}}',
                  border: OutlineInputBorder(),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: const TextStyle(
                    color: LumisTheme.errRed,
                    fontSize: 12,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _import,
          child: const Text('Import'),
        ),
      ],
    );
  }
}
