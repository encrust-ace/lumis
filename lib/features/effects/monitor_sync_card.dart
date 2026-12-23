import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/engine/screen_sync_sampler.dart';
import '../../core/haptics/lumis_haptics.dart';
import '../../core/models/device.dart';
import '../rooms/room_controller.dart';
import 'monitor_sync_controller.dart';

/// Native Linux Monitor Ambilight Sync card (and Android LAN Remote Toggle).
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
        return _AndroidRemoteMonitorSyncCard(monitorSync: monitorSync);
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
    final wledDevices = widget.roomController.devices
        .where((d) => d.protocol == LightProtocol.wled)
        .toList(growable: false);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.desktop_windows_outlined,
                    size: 18, color: LumisTheme.accent),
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
                            ? 'Native Wayland/PipeWire · ${ms.actualFps.toStringAsFixed(1)} FPS · ${cfg.layout.totalLeds} LEDs'
                            : 'Native Wayland/PipeWire · ${cfg.layout.totalLeds} LEDs',
                        style: const TextStyle(
                          color: LumisTheme.textMuted,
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
            if (ms.running && ms.previewLeds.isNotEmpty) ...[
              const SizedBox(height: 12),
              _MonitorPerimeterPreview(
                rgb: ms.previewLeds,
                layout: cfg.layout,
              ),
            ],
            const SizedBox(height: 12),
            if (wledDevices.isEmpty)
              const Text(
                'Add a WLED strip in Rooms to use Monitor Sync.',
                style: TextStyle(color: LumisTheme.textMuted, fontSize: 12),
              )
            else
              DropdownMenu<String>(
                initialSelection:
                    wledDevices.any((d) => d.host == cfg.wledIp)
                        ? wledDevices
                            .firstWhere((d) => d.host == cfg.wledIp)
                            .id
                        : null,
                expandedInsets: EdgeInsets.zero,
                label: const Text('Target WLED Strip'),
                dropdownMenuEntries: [
                  for (final d in wledDevices)
                    DropdownMenuEntry(
                      value: d.id,
                      label: '${d.name} (${d.host})',
                    ),
                ],
                onSelected: (id) {
                  if (id == null) return;
                  final device = wledDevices.firstWhere((d) => d.id == id);
                  ms.bindTargetDevice(device);
                },
              ),
            if (ms.localIp != null) ...[
              const SizedBox(height: 8),
              Text(
                'Phone remote API: ${ms.localIp}:${ms.remotePort}',
                style: const TextStyle(
                  color: LumisTheme.textMuted,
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
                label: Text(_showTuning ? 'Hide tuning' : 'Layout & tuning'),
              ),
            ),
            if (_showTuning) ...[
              const Divider(height: 12),
              Row(
                children: [
                  _EdgeCountField(
                    label: 'Right',
                    value: cfg.layout.right,
                    onChanged: (v) => ms.updateConfig(
                      cfg.copyWith(layout: cfg.layout.copyWith(right: v)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _EdgeCountField(
                    label: 'Top',
                    value: cfg.layout.top,
                    onChanged: (v) => ms.updateConfig(
                      cfg.copyWith(layout: cfg.layout.copyWith(top: v)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _EdgeCountField(
                    label: 'Left',
                    value: cfg.layout.left,
                    onChanged: (v) => ms.updateConfig(
                      cfg.copyWith(layout: cfg.layout.copyWith(left: v)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _EdgeCountField(
                    label: 'Bottom',
                    value: cfg.layout.bottom,
                    onChanged: (v) => ms.updateConfig(
                      cfg.copyWith(layout: cfg.layout.copyWith(bottom: v)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('Auto-crop black bars'),
                value: cfg.autoCropBlackBars,
                onChanged: (v) =>
                    ms.updateConfig(cfg.copyWith(autoCropBlackBars: v)),
              ),
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('Reverse top strip'),
                value: cfg.reverseTop,
                onChanged: (v) => ms.updateConfig(cfg.copyWith(reverseTop: v)),
              ),
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('Release WLED live mode on stop'),
                value: cfg.releaseOnExit,
                onChanged: (v) =>
                    ms.updateConfig(cfg.copyWith(releaseOnExit: v)),
              ),
              _SyncSlider(
                label: 'FPS',
                valueText: '${cfg.fps}',
                value: cfg.fps.toDouble(),
                min: 10,
                max: 60,
                divisions: 10,
                onChanged: (v) => ms.updateConfig(cfg.copyWith(fps: v.round())),
              ),
              _SyncSlider(
                label: 'Saturation',
                valueText: '${cfg.saturationBoost.toStringAsFixed(2)}×',
                value: cfg.saturationBoost,
                min: 0.8,
                max: 2.2,
                onChanged: (v) =>
                    ms.updateConfig(cfg.copyWith(saturationBoost: v)),
              ),
              _SyncSlider(
                label: 'Gamma',
                valueText: cfg.gamma.toStringAsFixed(2),
                value: cfg.gamma,
                min: 1.0,
                max: 2.5,
                onChanged: (v) => ms.updateConfig(cfg.copyWith(gamma: v)),
              ),
              _SyncSlider(
                label: 'Bottom cov',
                valueText: '${(cfg.bottomCoverage * 100).round()}%',
                value: cfg.bottomCoverage,
                min: 0.3,
                max: 1.0,
                onChanged: (v) =>
                    ms.updateConfig(cfg.copyWith(bottomCoverage: v)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AndroidRemoteMonitorSyncCard extends StatefulWidget {
  const _AndroidRemoteMonitorSyncCard({required this.monitorSync});

  final MonitorSyncController monitorSync;

  @override
  State<_AndroidRemoteMonitorSyncCard> createState() =>
      _AndroidRemoteMonitorSyncCardState();
}

class _AndroidRemoteMonitorSyncCardState
    extends State<_AndroidRemoteMonitorSyncCard> {
  late final TextEditingController _hostCtrl =
      TextEditingController(text: widget.monitorSync.config.remoteHost);
  late bool _editing = widget.monitorSync.config.remoteHost.trim().isEmpty;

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
    final isOn = status?.running ?? false;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.desktop_windows_outlined,
                  size: 18,
                  color: LumisTheme.accent,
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
                        : 'Remote toggle over same Wi-Fi/LAN',
                    style: const TextStyle(
                      color: LumisTheme.textMuted,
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

class _MonitorPerimeterPreview extends StatelessWidget {
  const _MonitorPerimeterPreview({
    required this.rgb,
    required this.layout,
  });

  final Uint8List rgb;
  final MonitorLayout layout;

  Color _px(int index) {
    final o = index * 3;
    if (o + 2 >= rgb.length) return Colors.black;
    return Color.fromARGB(255, rgb[o], rgb[o + 1], rgb[o + 2]);
  }

  @override
  Widget build(BuildContext context) {
    final rStart = 0;
    final tStart = layout.right;
    final lStart = tStart + layout.top;
    final bStart = lStart + layout.left;

    return Container(
      height: 88,
      decoration: BoxDecoration(
        color: LumisTheme.bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        children: [
          // Top strip
          SizedBox(
            height: 8,
            child: Row(
              children: [
                for (var i = 0; i < layout.top; i++)
                  Expanded(child: Container(color: _px(tStart + i))),
              ],
            ),
          ),
          // Left + center + Right
          Expanded(
            child: Row(
              children: [
                SizedBox(
                  width: 8,
                  child: Column(
                    children: [
                      for (var i = 0; i < layout.left; i++)
                        Expanded(child: Container(color: _px(lStart + i))),
                    ],
                  ),
                ),
                const Expanded(
                  child: Center(
                    child: Text(
                      'MONITOR',
                      style: TextStyle(
                        color: LumisTheme.textMuted,
                        fontSize: 10,
                        letterSpacing: 2,
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  width: 8,
                  child: Column(
                    children: [
                      for (var i = layout.right - 1; i >= 0; i--)
                        Expanded(child: Container(color: _px(rStart + i))),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // Bottom strip
          SizedBox(
            height: 8,
            child: Row(
              children: [
                for (var i = 0; i < layout.bottom; i++)
                  Expanded(child: Container(color: _px(bStart + i))),
              ],
            ),
          ),
        ],
      ),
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
            style: const TextStyle(color: LumisTheme.textMuted, fontSize: 11),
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
            style: const TextStyle(color: LumisTheme.textMuted, fontSize: 12),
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
