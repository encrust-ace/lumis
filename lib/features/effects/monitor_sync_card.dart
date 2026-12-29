import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/engine/screen_sync_sampler.dart';
import '../../core/haptics/lumis_haptics.dart';
import '../../core/models/device.dart';
import '../lights/lights_controller.dart';
import 'monitor_sync_controller.dart';

/// Native Linux multi-zone Monitor Sync card (and Android LAN Remote Toggle).
class MonitorSyncCard extends StatelessWidget {
  const MonitorSyncCard({
    super.key,
    required this.monitorSync,
    required this.roomController,
  });

  final MonitorSyncController monitorSync;
  final RoomController roomController;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: monitorSync,
      builder: (context, _) {
        if (monitorSync.isLinuxNative) {
          return _LinuxMonitorSyncCard(
            monitorSync: monitorSync,
            roomController: roomController,
          );
        }
        return _AndroidRemoteMonitorSyncCard(
          monitorSync: monitorSync,
          roomController: roomController,
        );
      },
    );
  }
}

class _LinuxMonitorSyncCard extends StatefulWidget {
  const _LinuxMonitorSyncCard({
    required this.monitorSync,
    required this.roomController,
  });

  final MonitorSyncController monitorSync;
  final RoomController roomController;

  @override
  State<_LinuxMonitorSyncCard> createState() => _LinuxMonitorSyncCardState();
}

class _LinuxMonitorSyncCardState extends State<_LinuxMonitorSyncCard> {
  bool _showTuning = false;

  @override
  Widget build(BuildContext context) {
    final ms = widget.monitorSync;
    final cfg = ms.config;
    final targets = cfg.targets;
    final hasPerimeter = targets.any((t) => t.role == SyncZoneRole.perimeter);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.desktop_windows_outlined,
                  size: 18,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Monitor Backlight Sync',
                        style: Theme.of(context)
                            .textTheme
                            .titleSmall
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      Text(
                        ms.running
                            ? '${ms.actualFps.toStringAsFixed(1)} FPS · ${ms.enabledTargets.length} synced · ${ms.totalEnabledLeds} LEDs'
                            : 'Wayland/PipeWire · ${targets.length} light${targets.length == 1 ? '' : 's'} configured',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: () {
                    LumisHaptics.toggle();
                    if (ms.running) {
                      ms.stop();
                    } else {
                      ms.start();
                    }
                  },
                  icon: Icon(
                    ms.running ? Icons.stop : Icons.play_arrow,
                    size: 18,
                  ),
                  label: Text(ms.running ? 'Stop' : 'Start'),
                ),
              ],
            ),
            if (ms.statusMessage != null) ...[
              const SizedBox(height: 8),
              Text(
                ms.statusMessage!,
                style: const TextStyle(
                  color: LumisTheme.warnAmber,
                  fontSize: 12,
                ),
              ),
            ],
            if (targets.isNotEmpty) ...[
              const SizedBox(height: 12),
              _MonitorSetupPreview(
                targets: targets,
                layout: cfg.layout,
                running: ms.running,
                previewFor: ms.running ? ms.previewFor : (_) => null,
              ),
            ],
            const SizedBox(height: 12),

            // Synced Lights header + Add button
            Row(
              children: [
                Text(
                  'SYNCED LIGHTS',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        letterSpacing: 1.2,
                      ),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: () => _showZoneEditorDialog(
                    context,
                    monitorSync: ms,
                    roomController: widget.roomController,
                  ),
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('Add light'),
                ),
              ],
            ),
            if (targets.isEmpty)
              Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text(
                  'Add your monitor backlight strip, vertical stands, or side desk strips.',
                  style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12),
                ),
              )
            else
              for (final t in targets) ...[
                _SyncedZoneTile(
                  target: t,
                  displayName: _displayNameFor(widget.roomController, t),
                  previewRgb: ms.running ? ms.previewFor(t.deviceId) : null,
                  onToggle: (v) {
                    LumisHaptics.toggle();
                    ms.toggleTarget(t.deviceId, v);
                  },
                  onEdit: () => _showZoneEditorDialog(
                    context,
                    monitorSync: ms,
                    roomController: widget.roomController,
                    existing: t,
                  ),
                  onRemove: () {
                    LumisHaptics.destructive();
                    ms.removeTarget(t.deviceId);
                  },
                ),
                const SizedBox(height: 6),
              ],

            const SizedBox(height: 8),
            _IntensitySelector(
              selected: cfg.intensity,
              onChanged: (preset) {
                LumisHaptics.toggle();
                ms.updateConfig(cfg.withIntensity(preset));
              },
            ),
            if (ms.localIp != null) ...[
              const SizedBox(height: 6),
              Text(
                'Phone remote API: ${ms.localIp}:${ms.remotePort}',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontSize: 11,
                ),
              ),
            ],
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => setState(() => _showTuning = !_showTuning),
                icon: Icon(
                  _showTuning ? Icons.expand_less : Icons.tune,
                  size: 16,
                ),
                label: Text(_showTuning ? 'Hide tuning' : 'Sync tuning'),
              ),
            ),
            if (_showTuning) ...[
              const Divider(height: 12),
              _SyncTuningPanel(
                config: cfg,
                hasPerimeter: hasPerimeter,
                onChanged: (next, {debounce = false}) => ms.updateConfig(next),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _IntensitySelector extends StatelessWidget {
  const _IntensitySelector({
    required this.selected,
    required this.onChanged,
  });

  final SyncIntensity selected;
  final ValueChanged<SyncIntensity> onChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: SegmentedButton<SyncIntensity>(
        showSelectedIcon: false,
        style: const ButtonStyle(
          visualDensity: VisualDensity.compact,
          padding: WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          ),
          textStyle: WidgetStatePropertyAll(
            TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
          ),
        ),
        segments: [
          for (final preset in SyncIntensity.values)
            ButtonSegment<SyncIntensity>(
              value: preset,
              label: Text(
                preset.label,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        selected: {selected},
        onSelectionChanged: (selection) {
          if (selection.isEmpty) return;
          onChanged(selection.first);
        },
      ),
    );
  }
}

class _SyncTuningPanel extends StatelessWidget {
  const _SyncTuningPanel({
    required this.config,
    required this.hasPerimeter,
    required this.onChanged,
  });

  final ScreenSyncConfig config;
  final bool hasPerimeter;
  final void Function(ScreenSyncConfig next, {bool debounce}) onChanged;

  @override
  Widget build(BuildContext context) {
    final cfg = config;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (hasPerimeter) ...[
          Text(
            'PERIMETER LEDS',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  letterSpacing: 1.1,
                ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              _EdgeCountField(
                label: 'Right',
                value: cfg.layout.right,
                onChanged: (v) => onChanged(
                  cfg.copyWith(layout: cfg.layout.copyWith(right: v)),
                ),
              ),
              const SizedBox(width: 8),
              _EdgeCountField(
                label: 'Top',
                value: cfg.layout.top,
                onChanged: (v) => onChanged(
                  cfg.copyWith(layout: cfg.layout.copyWith(top: v)),
                ),
              ),
              const SizedBox(width: 8),
              _EdgeCountField(
                label: 'Left',
                value: cfg.layout.left,
                onChanged: (v) => onChanged(
                  cfg.copyWith(layout: cfg.layout.copyWith(left: v)),
                ),
              ),
              const SizedBox(width: 8),
              _EdgeCountField(
                label: 'Bottom',
                value: cfg.layout.bottom,
                onChanged: (v) => onChanged(
                  cfg.copyWith(layout: cfg.layout.copyWith(bottom: v)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('Reverse top strip'),
            value: cfg.reverseTop,
            onChanged: (v) => onChanged(cfg.copyWith(reverseTop: v)),
          ),
          _SyncSlider(
            label: 'Bottom cov',
            valueText: '${(cfg.bottomCoverage * 100).round()}%',
            value: cfg.bottomCoverage,
            min: 0.3,
            max: 1.0,
            onChanged: (v) =>
                onChanged(cfg.copyWith(bottomCoverage: v), debounce: true),
          ),
          const Divider(height: 12),
        ],
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text('Auto-crop black bars'),
          value: cfg.autoCropBlackBars,
          onChanged: (v) => onChanged(cfg.copyWith(autoCropBlackBars: v)),
        ),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text('Release WLED live mode on stop'),
          value: cfg.releaseOnExit,
          onChanged: (v) => onChanged(cfg.copyWith(releaseOnExit: v)),
        ),
        _SyncSlider(
          label: 'FPS',
          valueText: '${cfg.fps}',
          value: cfg.fps.toDouble().clamp(10, 30),
          min: 10,
          max: 30,
          divisions: 4,
          onChanged: (v) =>
              onChanged(cfg.copyWith(fps: v.round()), debounce: true),
        ),
        _SyncSlider(
          label: 'Saturation',
          valueText: '${cfg.saturationBoost.toStringAsFixed(2)}×',
          value: cfg.saturationBoost,
          min: 0.8,
          max: 2.2,
          onChanged: (v) =>
              onChanged(cfg.copyWith(saturationBoost: v), debounce: true),
        ),
        _SyncSlider(
          label: 'Gamma',
          valueText: cfg.gamma.toStringAsFixed(2),
          value: cfg.gamma,
          min: 1.0,
          max: 2.5,
          onChanged: (v) => onChanged(cfg.copyWith(gamma: v), debounce: true),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: () {
              const d = ScreenSyncConfig();
              onChanged(
                cfg.copyWith(
                  fps: d.fps,
                  saturationBoost: d.saturationBoost,
                  gamma: d.gamma,
                  brightness: d.brightness,
                  blackThreshold: d.blackThreshold,
                  smoothing: d.smoothing,
                  decaySmoothing: d.decaySmoothing,
                  autoCropBlackBars: d.autoCropBlackBars,
                  releaseOnExit: d.releaseOnExit,
                  antiFlicker: d.antiFlicker,
                  deadband: d.deadband,
                  minBacklight: d.minBacklight,
                  intensity: d.intensity,
                  reverseTop: d.reverseTop,
                  bottomCoverage: d.bottomCoverage,
                ),
              );
            },
            icon: const Icon(Icons.restart_alt_rounded, size: 18),
            label: const Text('Reset defaults'),
          ),
        ),
      ],
    );
  }
}

String _displayNameFor(RoomController rc, SyncZoneTarget target) {
  for (final d in rc.devices) {
    if (d.id == target.deviceId) return d.name;
  }
  return target.name;
}

class _SyncedZoneTile extends StatelessWidget {
  const _SyncedZoneTile({
    required this.target,
    required this.displayName,
    required this.previewRgb,
    required this.onToggle,
    required this.onEdit,
    required this.onRemove,
  });

  final SyncZoneTarget target;
  final String displayName;
  final Uint8List? previewRgb;
  final ValueChanged<bool> onToggle;
  final VoidCallback onEdit;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final pixels = previewRgb == null ? 0 : previewRgb!.length ~/ 3;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: onEdit,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        displayName,
                        style: const TextStyle(
                          fontWeight: FontWeight.w500,
                          fontSize: 13,
                        ),
                      ),
                      Text(
                        '${target.role.label} · ${(target.brightnessScale * 100).round()}%'
                        '${target.protocol != LightProtocol.wiz ? ' · ${target.ledCount}px' : ' · WiZ'}',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Switch(value: target.enabled, onChanged: onToggle),
              PopupMenuButton<String>(
                icon: Icon(
                  Icons.more_vert,
                  size: 16,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                onSelected: (v) {
                  if (v == 'edit') onEdit();
                  if (v == 'remove') onRemove();
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'edit', child: Text('Edit zone')),
                  PopupMenuItem(
                    value: 'remove',
                    child: Text(
                      'Remove',
                      style: TextStyle(color: LumisTheme.errRed),
                    ),
                  ),
                ],
              ),
            ],
          ),
          if (previewRgb != null &&
              pixels > 0 &&
              target.role != SyncZoneRole.perimeter) ...[
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: SizedBox(
                height: 6,
                child: Row(
                  children: [
                    for (var i = 0; i < pixels && i < 32; i++)
                      Expanded(
                        child: Container(
                          color: Color.fromARGB(
                            255,
                            previewRgb![(i * pixels ~/ (pixels < 32 ? pixels : 32)) * 3],
                            previewRgb![(i * pixels ~/ (pixels < 32 ? pixels : 32)) * 3 + 1],
                            previewRgb![(i * pixels ~/ (pixels < 32 ? pixels : 32)) * 3 + 2],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

Future<void> _showZoneEditorDialog(
  BuildContext context, {
  required MonitorSyncController monitorSync,
  required RoomController roomController,
  SyncZoneTarget? existing,
  ScreenSyncConfig? activeConfig,
  Future<void> Function(SyncZoneTarget target)? onSaveTarget,
}) async {
  await showDialog<void>(
    context: context,
    builder: (_) => _ZoneEditorDialog(
      monitorSync: monitorSync,
      roomController: roomController,
      existing: existing,
      activeConfig: activeConfig,
      onSaveTarget: onSaveTarget,
    ),
  );
}

class _ZoneEditorDialog extends StatefulWidget {
  const _ZoneEditorDialog({
    required this.monitorSync,
    required this.roomController,
    this.existing,
    this.activeConfig,
    this.onSaveTarget,
  });

  final MonitorSyncController monitorSync;
  final RoomController roomController;
  final SyncZoneTarget? existing;
  final ScreenSyncConfig? activeConfig;
  final Future<void> Function(SyncZoneTarget target)? onSaveTarget;

  @override
  State<_ZoneEditorDialog> createState() => _ZoneEditorDialogState();
}

class _ZoneEditorDialogState extends State<_ZoneEditorDialog> {
  ScreenSyncConfig get _cfg =>
      widget.activeConfig ?? widget.monitorSync.config;

  late final List<LightDevice> _available = () {
    final addedIds = widget.existing != null
        ? const <String>{}
        : _cfg.targets.map((t) => t.deviceId).toSet();
    return widget.roomController.devices
        .where(
          (d) =>
              (d.protocol == LightProtocol.wled ||
                  d.protocol == LightProtocol.wiz ||
                  d.capabilities.supportsDdp) &&
              !addedIds.contains(d.id),
        )
        .toList(growable: false);
  }();

  late String? _deviceId;
  late SyncZoneRole _role;
  late SyncResponseFeel _feel;
  late double _brightness;
  late bool _reverse;
  late final TextEditingController _ledsCtrl;

  @override
  void initState() {
    super.initState();
    final ex = widget.existing;
    _deviceId = ex?.deviceId ?? (_available.isNotEmpty ? _available.first.id : null);
    _role = ex?.role ?? SyncZoneRole.leftStand;
    _feel = ex?.feel ?? _role.defaultFeel;
    _brightness = ex?.brightnessScale ?? _role.defaultBrightness;
    _reverse = ex?.reverse ?? false;
    final defaultLeds = ex?.ledCount ??
        (_available.any((d) => d.id == _deviceId)
            ? _available.firstWhere((d) => d.id == _deviceId).capabilities.pixelCount
            : 60);
    _ledsCtrl = TextEditingController(text: '$defaultLeds');
  }

  @override
  void dispose() {
    _ledsCtrl.dispose();
    super.dispose();
  }

  void _applyRoleDefaults(SyncZoneRole role) {
    setState(() {
      _role = role;
      _feel = role.defaultFeel;
      _brightness = role.defaultBrightness;
    });
  }

  Future<void> _save() async {
    final ex = widget.existing;
    final device = _available.where((d) => d.id == _deviceId).isNotEmpty
        ? _available.firstWhere((d) => d.id == _deviceId)
        : null;
    if (device == null && ex == null) return;

    final protocol = ex?.protocol ?? device!.protocol;
    final parsedLeds = protocol != LightProtocol.wiz
        ? (int.tryParse(_ledsCtrl.text.trim()) ?? 60).clamp(1, 2000)
        : 1;

    final target = SyncZoneTarget(
      deviceId: ex?.deviceId ?? device!.id,
      name: ex?.name ?? device!.name,
      protocol: protocol,
      host: ex?.host ?? device!.host,
      port: protocol == LightProtocol.wiz ? 38899 : (ex?.port ?? device!.ddpPort),
      ledCount: _role == SyncZoneRole.perimeter
          ? _cfg.layout.totalLeds
          : parsedLeds,
      role: _role,
      brightnessScale: _brightness,
      feel: _feel,
      reverse: _reverse,
      enabled: ex?.enabled ?? true,
    );

    if (widget.onSaveTarget != null) {
      await widget.onSaveTarget!(target);
    } else {
      await widget.monitorSync.addOrUpdateTarget(target);
    }
    LumisHaptics.confirm();
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.existing != null;
    final currentDevice = _available.where((d) => d.id == _deviceId).isNotEmpty
        ? _available.firstWhere((d) => d.id == _deviceId)
        : null;
    final isWled =
        (widget.existing?.protocol ?? currentDevice?.protocol) != LightProtocol.wiz;

    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 24),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      title: Text(isEditing ? 'Edit Sync Zone' : 'Add Light to Sync'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!isEditing) ...[
                if (_available.isEmpty)
                  Text(
                    widget.monitorSync.config.targets.isEmpty
                        ? 'Add a WLED or WiZ light in Rooms first.'
                        : 'All your WLED and WiZ lights are already added to Sync.',
                    style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                  )
                else
                  DropdownMenu<String>(
                    initialSelection: _deviceId,
                    expandedInsets: EdgeInsets.zero,
                    label: const Text('Light'),
                    dropdownMenuEntries: [
                      for (final d in _available)
                        DropdownMenuEntry(
                          value: d.id,
                          label: '${d.name} (${d.protocol.name.toUpperCase()})',
                        ),
                    ],
                    onSelected: (v) {
                      if (v == null) return;
                      final dev = _available.firstWhere((d) => d.id == v);
                      setState(() {
                        _deviceId = v;
                        _ledsCtrl.text = '${dev.capabilities.pixelCount}';
                      });
                    },
                  ),
                const SizedBox(height: 12),
              ],
              DropdownMenu<SyncZoneRole>(
                initialSelection: _role,
                expandedInsets: EdgeInsets.zero,
                label: const Text('Placement relative to monitor'),
                dropdownMenuEntries: [
                  for (final r in SyncZoneRole.values)
                    DropdownMenuEntry(value: r, label: r.label),
                ],
                onSelected: (v) {
                  if (v != null) _applyRoleDefaults(v);
                },
              ),
              const SizedBox(height: 6),
              Text(
                _role.description,
                style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12),
              ),
              const SizedBox(height: 10),
              _SyncSlider(
                label: 'Brightness',
                valueText: '${(_brightness * 100).round()}%',
                value: _brightness,
                min: 0.1,
                max: 1.0,
                onChanged: (v) => setState(() => _brightness = v),
              ),
              if (isWled && _role != SyncZoneRole.perimeter) ...[
                const SizedBox(height: 8),
                TextField(
                  controller: _ledsCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'LED count',
                    isDense: true,
                  ),
                ),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Reverse LED direction'),
                  value: _reverse,
                  onChanged: (v) => setState(() => _reverse = v),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: (_deviceId == null && !isEditing) ? null : _save,
          child: Text(isEditing ? 'Save' : 'Add'),
        ),
      ],
    );
  }
}

class _AndroidRemoteMonitorSyncCard extends StatefulWidget {
  const _AndroidRemoteMonitorSyncCard({
    required this.monitorSync,
    required this.roomController,
  });

  final MonitorSyncController monitorSync;
  final RoomController roomController;

  @override
  State<_AndroidRemoteMonitorSyncCard> createState() =>
      _AndroidRemoteMonitorSyncCardState();
}

class _AndroidRemoteMonitorSyncCardState
    extends State<_AndroidRemoteMonitorSyncCard> {
  late final TextEditingController _hostCtrl =
      TextEditingController(text: widget.monitorSync.config.remoteHost);
  late bool _editing = widget.monitorSync.config.remoteHost.trim().isEmpty;
  bool _showTuning = false;

  @override
  void dispose() {
    _hostCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveHost() async {
    final trimmed = _hostCtrl.text.trim();
    if (trimmed.isEmpty) return;
    LumisHaptics.confirm();
    await widget.monitorSync.setRemoteHost(trimmed);
    if (mounted) {
      setState(() => _editing = false);
    }
    await widget.monitorSync.refreshRemoteStatus();
  }

  @override
  Widget build(BuildContext context) {
    final ms = widget.monitorSync;
    final savedHost = ms.config.remoteHost.trim();
    final status = ms.remoteStatus;
    final remoteCfg = ms.remoteConfig;
    final isOn = status?.running ?? false;
    final isOnline = status != null && remoteCfg != null;
    final hasPerimeter =
        remoteCfg?.targets.any((t) => t.role == SyncZoneRole.perimeter) ??
            false;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.desktop_windows_outlined,
                  size: 18,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Desktop Monitor Sync',
                    style: Theme.of(context)
                        .textTheme
                        .titleSmall
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text(
                    status != null
                        ? '${status.hostname} · ${status.running ? 'Running (${status.fps.toStringAsFixed(0)} FPS)' : 'Stopped'}'
                        : savedHost.isNotEmpty
                        ? '$savedHost:${ms.remotePort}'
                        : 'Remote control over same Wi-Fi/LAN',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontSize: 12,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (!_editing && savedHost.isNotEmpty)
                  IconButton(
                    tooltip: 'Refresh status',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.refresh, size: 18),
                    onPressed: ms.remoteBusy
                        ? null
                        : () {
                            LumisHaptics.tick();
                            ms.refreshRemoteStatus();
                          },
                  ),
                if (!_editing && savedHost.isNotEmpty)
                  IconButton(
                    tooltip: 'Edit PC IP',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    onPressed: () {
                      _hostCtrl.text = savedHost;
                      setState(() => _editing = true);
                    },
                  ),
                Switch(
                  value: isOn,
                  onChanged: ms.remoteBusy || savedHost.isEmpty
                      ? null
                      : (v) async {
                          LumisHaptics.toggle();
                          await ms.toggleRemoteSync(v);
                        },
                ),
              ],
            ),
            if (_editing || savedHost.isEmpty) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _hostCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Linux PC IP',
                        hintText: '192.168.1.20',
                        isDense: true,
                      ),
                      onSubmitted: (_) => _saveHost(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (savedHost.isNotEmpty)
                    TextButton(
                      onPressed: () => setState(() => _editing = false),
                      child: const Text('Cancel'),
                    ),
                  FilledButton.tonal(
                    onPressed: ms.remoteBusy ? null : _saveHost,
                    child: const Text('Save'),
                  ),
                ],
              ),
            ],
            if (isOnline && !_editing) ...[
              const Divider(height: 18),
              if (remoteCfg.targets.isNotEmpty) ...[
                _MonitorSetupPreview(
                  targets: remoteCfg.targets,
                  layout: remoteCfg.layout,
                  running: isOn,
                  previewFor: (_) => null,
                ),
                const SizedBox(height: 12),
              ],
              Row(
                children: [
                  Text(
                    'SYNCED LIGHTS',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                          letterSpacing: 1.1,
                        ),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: () => _showZoneEditorDialog(
                      context,
                      monitorSync: ms,
                      roomController: widget.roomController,
                      activeConfig: remoteCfg,
                      onSaveTarget: ms.addOrUpdateRemoteTarget,
                    ),
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('Add light'),
                  ),
                ],
              ),
              if (remoteCfg.targets.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    'Add your monitor backlight strip, vertical stands, or side desk strips.',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontSize: 12,
                    ),
                  ),
                )
              else
                for (final t in remoteCfg.targets) ...[
                  _SyncedZoneTile(
                    target: t,
                    displayName: _displayNameFor(widget.roomController, t),
                    previewRgb: null,
                    onToggle: (v) {
                      LumisHaptics.toggle();
                      ms.toggleRemoteTarget(t.deviceId, v);
                    },
                    onEdit: () => _showZoneEditorDialog(
                      context,
                      monitorSync: ms,
                      roomController: widget.roomController,
                      existing: t,
                      activeConfig: remoteCfg,
                      onSaveTarget: ms.addOrUpdateRemoteTarget,
                    ),
                    onRemove: () {
                      LumisHaptics.destructive();
                      ms.removeRemoteTarget(t.deviceId);
                    },
                  ),
                  const SizedBox(height: 6),
                ],
              const SizedBox(height: 8),
              _IntensitySelector(
                selected: remoteCfg.intensity,
                onChanged: (preset) {
                  LumisHaptics.toggle();
                  ms.updateRemoteConfig(remoteCfg.withIntensity(preset));
                },
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => setState(() => _showTuning = !_showTuning),
                  icon: Icon(
                    _showTuning ? Icons.expand_less : Icons.tune,
                    size: 16,
                  ),
                  label: Text(_showTuning ? 'Hide tuning' : 'Sync tuning'),
                ),
              ),
              if (_showTuning) ...[
                const Divider(height: 12),
                _SyncTuningPanel(
                  config: remoteCfg,
                  hasPerimeter: hasPerimeter,
                  onChanged: (next, {debounce = false}) =>
                      ms.updateRemoteConfig(next, debounce: debounce),
                ),
              ],
            ],
            if (ms.statusMessage != null) ...[
              const SizedBox(height: 8),
              Text(
                ms.statusMessage!,
                style: const TextStyle(
                  color: LumisTheme.warnAmber,
                  fontSize: 12,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MonitorSetupPreview extends StatelessWidget {
  const _MonitorSetupPreview({
    required this.targets,
    required this.layout,
    required this.running,
    required this.previewFor,
  });

  final List<SyncZoneTarget> targets;
  final MonitorLayout layout;
  final bool running;
  final Uint8List? Function(String deviceId) previewFor;

  Color _px(Uint8List rgb, int index) {
    final o = index * 3;
    if (o + 2 >= rgb.length) return Colors.black;
    return Color.fromARGB(255, rgb[o], rgb[o + 1], rgb[o + 2]);
  }

  Color _avgColor(Uint8List rgb) {
    final count = rgb.length ~/ 3;
    if (count <= 0) return Colors.black;
    var r = 0, g = 0, b = 0;
    for (var i = 0; i < count; i++) {
      r += rgb[i * 3];
      g += rgb[i * 3 + 1];
      b += rgb[i * 3 + 2];
    }
    return Color.fromARGB(255, r ~/ count, g ~/ count, b ~/ count);
  }

  SyncZoneTarget? _firstEnabled(SyncZoneRole role) {
    for (final t in targets) {
      if (t.enabled && t.role == role) return t;
    }
    return null;
  }

  Widget _horizontalStrip(
    BuildContext context,
    SyncZoneTarget target,
    Color idleColor,
  ) {
    final rgb = previewFor(target.deviceId);
    final pixels = rgb == null ? 0 : rgb.length ~/ 3;
    final sampleCount = pixels > 0 ? pixels.clamp(1, 24) : 6;
    return Expanded(
      child: Tooltip(
        message: target.name,
        child: Container(
          height: 8,
          margin: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(4),
            border: Border.all(
              color: Theme.of(context).colorScheme.outlineVariant,
              width: 0.6,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Row(
            children: [
              for (var i = 0; i < sampleCount; i++)
                Expanded(
                  child: Container(
                    color: pixels > 0
                        ? _px(rgb!, (i * pixels) ~/ sampleCount)
                        : idleColor,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _verticalStand(
    BuildContext context,
    SyncZoneTarget target,
    Color idleColor,
    double height,
  ) {
    final rgb = previewFor(target.deviceId);
    final pixels = rgb == null ? 0 : rgb.length ~/ 3;
    final sampleCount = pixels > 0 ? pixels.clamp(1, 16) : 5;
    return Tooltip(
      message: target.name,
      child: Container(
        width: 9,
        height: height,
        margin: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(4),
          border: Border.all(
            color: Theme.of(context).colorScheme.outlineVariant,
            width: 0.6,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            for (var i = sampleCount - 1; i >= 0; i--)
              Expanded(
                child: Container(
                  color: pixels > 0
                      ? _px(rgb!, (i * pixels) ~/ sampleCount)
                      : idleColor,
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final perimeter = _firstEnabled(SyncZoneRole.perimeter);
    final leftStand = _firstEnabled(SyncZoneRole.leftStand);
    final rightStand = _firstEnabled(SyncZoneRole.rightStand);
    final leftWing = _firstEnabled(SyncZoneRole.leftWing);
    final rightWing = _firstEnabled(SyncZoneRole.rightWing);
    final ambient = _firstEnabled(SyncZoneRole.ambient);

    final idleColor = scheme.primary.withValues(alpha: running ? 0.45 : 0.22);
    final perimeterRgb =
        perimeter != null ? previewFor(perimeter.deviceId) : null;
    final hasPerimPixels =
        perimeterRgb != null && perimeterRgb.length >= layout.totalLeds * 3;
    final ambientRgb = ambient != null ? previewFor(ambient.deviceId) : null;
    final ambientColor = ambientRgb != null && ambientRgb.isNotEmpty
        ? _avgColor(ambientRgb).withValues(alpha: 0.22)
        : (ambient != null
            ? scheme.primary.withValues(alpha: running ? 0.14 : 0.08)
            : Colors.transparent);

    final rStart = 0;
    final tStart = layout.right;
    final lStart = tStart + layout.top;
    final bStart = lStart + layout.left;

    final hasWings = leftWing != null || rightWing != null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 560;
        final monitorHeight = wide ? 132.0 : 96.0;
        final standHeight = monitorHeight * 0.82;

        Widget monitorBox = Container(
          height: monitorHeight,
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: perimeter != null ? scheme.primary : scheme.outlineVariant,
              width: perimeter != null ? 1.5 : 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: perimeter != null
              ? Column(
                  children: [
                    SizedBox(
                      height: 8,
                      child: hasPerimPixels
                          ? Row(
                              children: [
                                for (var i = 0; i < layout.top; i++)
                                  Expanded(
                                    child: Container(
                                      color: _px(perimeterRgb, tStart + i),
                                    ),
                                  ),
                              ],
                            )
                          : Container(color: idleColor),
                    ),
                    Expanded(
                      child: Row(
                        children: [
                          SizedBox(
                            width: 8,
                            child: hasPerimPixels
                                ? Column(
                                    children: [
                                      for (var i = 0; i < layout.left; i++)
                                        Expanded(
                                          child: Container(
                                            color:
                                                _px(perimeterRgb, lStart + i),
                                          ),
                                        ),
                                    ],
                                  )
                                : Container(color: idleColor),
                          ),
                          Expanded(
                            child: Center(
                              child: Text(
                                'MONITOR',
                                style: TextStyle(
                                  color: scheme.onSurfaceVariant,
                                  fontSize: 10,
                                  letterSpacing: 2,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 8,
                            child: hasPerimPixels
                                ? Column(
                                    children: [
                                      for (var i = layout.right - 1;
                                          i >= 0;
                                          i--)
                                        Expanded(
                                          child: Container(
                                            color:
                                                _px(perimeterRgb, rStart + i),
                                          ),
                                        ),
                                    ],
                                  )
                                : Container(color: idleColor),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(
                      height: 8,
                      child: hasPerimPixels
                          ? Row(
                              children: [
                                for (var i = 0; i < layout.bottom; i++)
                                  Expanded(
                                    child: Container(
                                      color: _px(perimeterRgb, bStart + i),
                                    ),
                                  ),
                              ],
                            )
                          : Container(color: idleColor),
                    ),
                  ],
                )
              : Center(
                  child: Text(
                    'MONITOR',
                    style: TextStyle(
                      color: scheme.onSurfaceVariant,
                      fontSize: 10,
                      letterSpacing: 2,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
        );

        if (perimeter != null) {
          monitorBox = Tooltip(message: perimeter.name, child: monitorBox);
        }

        final monitorSlot = hasWings
            ? Expanded(flex: 3, child: monitorBox)
            : Expanded(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: monitorBox,
                ),
              );

        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLowest,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: ambient != null
                  ? scheme.primary.withValues(alpha: 0.35)
                  : scheme.outlineVariant.withValues(alpha: 0.5),
            ),
            gradient: ambient != null
                ? RadialGradient(
                    radius: 1.1,
                    colors: [ambientColor, scheme.surfaceContainerLowest],
                  )
                : null,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (leftWing != null)
                    _horizontalStrip(context, leftWing, idleColor),
                  if (leftStand != null)
                    _verticalStand(context, leftStand, idleColor, standHeight),
                  monitorSlot,
                  if (rightStand != null)
                    _verticalStand(
                        context, rightStand, idleColor, standHeight),
                  if (rightWing != null)
                    _horizontalStrip(context, rightWing, idleColor),
                ],
              ),
              if (ambient != null) ...[
                const SizedBox(height: 8),
                Text(
                  'AMBIENT · ${ambient.name.toUpperCase()}',
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 9,
                    letterSpacing: 1.2,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _EdgeCountField extends StatelessWidget {
  const _EdgeCountField({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        children: [
          Text(
            label,
            style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 11),
          ),
          const SizedBox(height: 2),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              InkWell(
                onTap: () => onChanged((value - 1).clamp(0, 500)),
                child: const Icon(Icons.remove, size: 16),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text(
                  '$value',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              InkWell(
                onTap: () => onChanged((value + 1).clamp(0, 500)),
                child: const Icon(Icons.add, size: 16),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SyncSlider extends StatelessWidget {
  const _SyncSlider({
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.divisions,
  });

  final String label;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final int? divisions;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 78,
          child: Text(
            label,
            style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12),
          ),
        ),
        Expanded(
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 48,
          child: Text(
            valueText,
            textAlign: TextAlign.right,
            style: Theme.of(context).textTheme.labelSmall,
          ),
        ),
      ],
    );
  }
}
