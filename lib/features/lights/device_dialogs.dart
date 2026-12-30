import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/haptics/lumis_haptics.dart';
import '../../core/models/device.dart';
import 'lights_controller.dart';

/// Compact reachability dot + RTT pill shared across Effects & System views.
class ReachabilityBadge extends StatelessWidget {
  const ReachabilityBadge({
    super.key,
    required this.status,
    this.rttMs,
  });

  final ReachabilityStatus status;
  final int? rttMs;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (color, label) = switch (status) {
      ReachabilityStatus.lanOnly => (LumisTheme.okGreen, rttMs != null ? '${rttMs}ms' : 'LAN'),
      ReachabilityStatus.reachable => (LumisTheme.okGreen, rttMs != null ? '${rttMs}ms' : 'Online'),
      ReachabilityStatus.timeout => (LumisTheme.warnAmber, 'Timeout'),
      ReachabilityStatus.offline => (LumisTheme.errRed, 'Offline'),
      ReachabilityStatus.unknown => (scheme.onSurfaceVariant, '—'),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.w500),
        ),
      ],
    );
  }
}

/// Opens a dialog to create or rename a room.
Future<void> showRoomEditorDialog(
  BuildContext context, {
  required RoomController controller,
  RoomRecord? existing,
}) async {
  final result = await showDialog<String>(
    context: context,
    builder: (_) => _RoomEditorDialog(
      title: existing == null ? 'Add Room' : 'Rename Room',
      confirmLabel: existing == null ? 'Add' : 'Save',
      initialName: existing?.name ?? '',
    ),
  );
  if (result == null || result.isEmpty) return;
  if (existing == null) {
    await controller.addRoom(result);
  } else {
    await controller.renameRoom(existing.id, result);
  }
}

class _RoomEditorDialog extends StatefulWidget {
  const _RoomEditorDialog({
    required this.title,
    required this.confirmLabel,
    this.initialName = '',
  });

  final String title;
  final String confirmLabel;
  final String initialName;

  @override
  State<_RoomEditorDialog> createState() => _RoomEditorDialogState();
}

class _RoomEditorDialogState extends State<_RoomEditorDialog> {
  late final TextEditingController _textCtrl =
      TextEditingController(text: widget.initialName);

  @override
  void dispose() {
    _textCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 24),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      title: Text(widget.title),
      content: TextField(
        controller: _textCtrl,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: 'Room name',
          hintText: 'e.g. Desk, Living Room, Bedroom',
        ),
        onSubmitted: (v) => Navigator.pop(context, v.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _textCtrl.text.trim()),
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}

/// Opens a dialog to add a new device or edit an existing one.
Future<void> showDeviceEditorDialog(
  BuildContext context, {
  required RoomController controller,
  LightDevice? existing,
}) async {
  await showDialog<void>(
    context: context,
    builder: (_) => _DeviceEditorDialog(
      controller: controller,
      existing: existing,
    ),
  );
}

class _DeviceEditorDialog extends StatefulWidget {
  const _DeviceEditorDialog({
    required this.controller,
    this.existing,
  });

  final RoomController controller;
  final LightDevice? existing;

  @override
  State<_DeviceEditorDialog> createState() => _DeviceEditorDialogState();
}

class _DeviceEditorDialogState extends State<_DeviceEditorDialog> {
  late final bool _isEditing = widget.existing != null;
  late final TextEditingController _nameCtrl =
      TextEditingController(text: widget.existing?.name ?? '');
  late final TextEditingController _hostCtrl =
      TextEditingController(text: widget.existing?.host ?? '');
  late final TextEditingController _portCtrl =
      TextEditingController(text: widget.existing?.port?.toString() ?? '');
  late final TextEditingController _pixelsCtrl = TextEditingController(
    text: (widget.existing?.capabilities.pixelCount ?? 60).toString(),
  );
  late final TextEditingController _macCtrl =
      TextEditingController(text: widget.existing?.macAddress ?? '');
  late final TextEditingController _haCtrl =
      TextEditingController(text: widget.existing?.haEntityId ?? '');
  late final TextEditingController _newRoomCtrl = TextEditingController();

  late LightProtocol _protocol;
  late String _roomId;
  late bool _streaming;
  late bool _supportsCct;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _protocol = existing?.protocol ?? LightProtocol.wled;
    if (_protocol == LightProtocol.mock) _protocol = LightProtocol.wled;
    final rooms = widget.controller.rooms;
    _roomId = existing?.roomId ??
        (widget.controller.selectedRoomId.isNotEmpty
            ? widget.controller.selectedRoomId
            : (rooms.isNotEmpty ? rooms.first.id : '__new__'));
    _streaming =
        existing?.streamingEnabled ?? (_protocol == LightProtocol.wled);
    _supportsCct =
        existing?.capabilities.supportsCct ?? (_protocol != LightProtocol.wled);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _hostCtrl.dispose();
    _portCtrl.dispose();
    _pixelsCtrl.dispose();
    _macCtrl.dispose();
    _haCtrl.dispose();
    _newRoomCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final host = _hostCtrl.text.trim();
    final name = _nameCtrl.text.trim();
    if (host.isEmpty) {
      setState(() => _errorText = 'IP address or hostname is required.');
      return;
    }
    if (name.isEmpty) {
      setState(() => _errorText = 'Device name is required.');
      return;
    }

    var targetRoomId = _roomId;
    if (targetRoomId == '__new__') {
      final rName = _newRoomCtrl.text.trim();
      final created = await widget.controller.addRoom(
        rName.isEmpty ? 'General' : rName,
      );
      targetRoomId = created.id;
    }

    final parsedPort = int.tryParse(_portCtrl.text.trim());
    final parsedPixels =
        (int.tryParse(_pixelsCtrl.text.trim()) ?? 1).clamp(1, 5000);
    final mac = _macCtrl.text.trim().isEmpty ? null : _macCtrl.text.trim();
    final ha = _haCtrl.text.trim().isEmpty ? null : _haCtrl.text.trim();
    final isWled = _protocol == LightProtocol.wled;
    final isEspHome = _protocol == LightProtocol.esphome;
    final supportsDdp = isWled || (isEspHome && _streaming);
    final existing = widget.existing;

    final id = existing?.id ??
        '${_protocol.name}_${host.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_')}';

    final device = LightDevice(
      id: id,
      name: name,
      roomId: targetRoomId,
      protocol: _protocol,
      host: host,
      port: parsedPort,
      macAddress: mac,
      mdnsName: existing?.mdnsName,
      haEntityId: ha,
      streamingEnabled: (isWled || isEspHome) ? _streaming : false,
      reachability: existing?.reachability ?? ReachabilityStatus.unknown,
      lastRttMs: existing?.lastRttMs,
      lastSeenAt: existing?.lastSeenAt,
      state: existing?.state ?? const LightState(),
      capabilities: DeviceCapabilities(
        supportsRgb: true,
        supportsCct: _supportsCct,
        supportsBrightness: true,
        supportsEffects: isWled,
        supportsDdp: supportsDdp,
        pixelCount: supportsDdp ? parsedPixels : 1,
      ),
    );

    if (_isEditing) {
      await widget.controller.updateDevice(device);
    } else {
      await widget.controller.addDevice(device);
    }
    LumisHaptics.confirm();
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final rooms = widget.controller.rooms;
    final isWled = _protocol == LightProtocol.wled;
    final isEspHome = _protocol == LightProtocol.esphome;
    final defaultPort = switch (_protocol) {
      LightProtocol.wiz => 38899,
      _ => 80,
    };

    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 24),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      title: Text(_isEditing ? 'Edit Device' : 'Add Device'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Name',
                  hintText: 'e.g. Desk Strip',
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Protocol',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
              const SizedBox(height: 8),
              SegmentedButton<LightProtocol>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(
                    value: LightProtocol.wled,
                    label: Text('WLED'),
                  ),
                  ButtonSegment(
                    value: LightProtocol.wiz,
                    label: Text('WiZ'),
                  ),
                  ButtonSegment(
                    value: LightProtocol.esphome,
                    label: Text('ESPHome'),
                  ),
                ],
                selected: {_protocol},
                onSelectionChanged: (selection) {
                  final v = selection.first;
                  setState(() {
                    _protocol = v;
                    if (v == LightProtocol.wled) {
                      _streaming = true;
                      _supportsCct = false;
                    } else {
                      _streaming = false;
                      _supportsCct = true;
                    }
                  });
                },
              ),
              const SizedBox(height: 16),
              DropdownMenu<String>(
                initialSelection: _roomId,
                expandedInsets: EdgeInsets.zero,
                label: const Text('Room'),
                dropdownMenuEntries: [
                  for (final r in rooms)
                    DropdownMenuEntry(value: r.id, label: r.name),
                  const DropdownMenuEntry(
                    value: '__new__',
                    label: '+ New room…',
                  ),
                ],
                onSelected: (v) {
                  if (v != null) setState(() => _roomId = v);
                },
              ),
              if (_roomId == '__new__') ...[
                const SizedBox(height: 8),
                TextField(
                  controller: _newRoomCtrl,
                  decoration: const InputDecoration(
                    labelText: 'New room name',
                    hintText: 'e.g. Studio',
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: _hostCtrl,
                      decoration: const InputDecoration(
                        labelText: 'IP / Hostname',
                        hintText: '192.168.1.41',
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _portCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: 'Port',
                        hintText: '$defaultPort',
                      ),
                    ),
                  ),
                ],
              ),
              if (isWled || isEspHome) ...[
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Enable DDP streaming'),
                  subtitle: isEspHome
                      ? const Text('UDP port 4048 (RGB, max ~480 LEDs)')
                      : null,
                  value: _streaming,
                  onChanged: (v) => setState(() => _streaming = v),
                ),
                if (isWled || _streaming) ...[
                  const SizedBox(height: 8),
                  TextField(
                    controller: _pixelsCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'LED pixel count',
                    ),
                  ),
                ],
              ],
              const SizedBox(height: 8),
              TextField(
                controller: _macCtrl,
                decoration: const InputDecoration(
                  labelText: 'MAC address (optional)',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _haCtrl,
                decoration: const InputDecoration(
                  labelText: 'HA entity ID (optional)',
                  hintText: 'light.desk_strip',
                ),
              ),
              if (_errorText != null) ...[
                const SizedBox(height: 12),
                Text(
                  _errorText!,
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
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _save,
          child: Text(_isEditing ? 'Save' : 'Add'),
        ),
      ],
    );
  }
}

/// Scans the local LAN for WiZ bulbs (UDP :38899) and WLED strips (HTTP `/json/info`).
Future<void> showScanLanDialog(
  BuildContext context, {
  required RoomController controller,
}) async {
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ScanLanDialog(controller: controller),
  );
}

class _ScanLanDialog extends StatefulWidget {
  const _ScanLanDialog({required this.controller});

  final RoomController controller;

  @override
  State<_ScanLanDialog> createState() => _ScanLanDialogState();
}

class _ScanLanDialogState extends State<_ScanLanDialog> {
  bool _scanning = true;
  double _progress = 0;
  String _stage = 'Starting LAN scan…';
  List<LightDevice> _found = const [];
  final Set<String> _addedIds = {};

  @override
  void initState() {
    super.initState();
    _startScan();
  }

  Future<void> _startScan() async {
    setState(() {
      _scanning = true;
      _progress = 0;
      _stage = 'Starting LAN scan…';
      _found = const [];
    });

    final results = await widget.controller.scanLan(
      onProgress: (p) {
        if (!mounted) return;
        setState(() {
          _stage = p.stage;
          _progress = p.fraction;
          _found = p.found;
        });
      },
    );

    if (!mounted) return;
    setState(() {
      _scanning = false;
      _progress = 1;
      _found = results;
      _stage = results.isEmpty
          ? 'No new WLED or WiZ devices found.'
          : 'Found ${results.length} new device${results.length == 1 ? '' : 's'}.';
    });
  }

  Future<void> _addOne(LightDevice device) async {
    final room = await widget.controller.ensureDefaultRoom();
    await widget.controller.addDevice(device.copyWith(roomId: room.id));
    LumisHaptics.confirm();
    if (!mounted) return;
    setState(() => _addedIds.add(device.id));
  }

  Future<void> _addAll() async {
    for (final d in _found) {
      if (!_addedIds.contains(d.id)) {
        await _addOne(d);
      }
    }
  }

  @override
  void dispose() {
    widget.controller.cancelScan();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final remaining = _found.where((d) => !_addedIds.contains(d.id)).toList();
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 24),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      title: const Text('Scan Local Network'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _stage,
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(value: _scanning ? _progress : 1),
            const SizedBox(height: 16),
            if (_found.isEmpty && !_scanning)
              Text(
                'You can also add WLED, WiZ, or ESPHome devices manually by IP. '
                'ESPHome auto-scan requires web_server: with a light entity.',
                style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 13),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 280),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: _found.length,
                  itemBuilder: (_, i) {
                    final d = _found[i];
                    final added = _addedIds.contains(d.id);
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(d.name),
                      subtitle: Text(
                        '${d.protocol.name.toUpperCase()} · ${d.host}'
                        '${d.capabilities.supportsDdp ? ' · ${d.capabilities.pixelCount}px' : ''}',
                      ),
                      trailing: added
                          ? const Icon(Icons.check, color: LumisTheme.okGreen)
                          : TextButton(
                              onPressed: () => _addOne(d),
                              child: const Text('Add'),
                            ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
      actions: [
        if (!_scanning)
          TextButton(
            onPressed: _startScan,
            child: const Text('Rescan'),
          ),
        if (remaining.length > 1)
          TextButton(
            onPressed: _addAll,
            child: const Text('Add all'),
          ),
        FilledButton(
          onPressed: () {
            widget.controller.cancelScan();
            Navigator.pop(context);
          },
          child: Text(_scanning ? 'Stop' : 'Done'),
        ),
      ],
    );
  }
}

/// Confirmation dialog before removing a device from the local registry.
Future<bool> confirmRemoveDevice(
  BuildContext context,
  LightDevice device,
) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Remove device?'),
      content: Text(
        'Remove "${device.name}" (${device.host}) from your local registry?',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: LumisTheme.errRed),
          onPressed: () {
            LumisHaptics.destructive();
            Navigator.pop(ctx, true);
          },
          child: const Text('Remove'),
        ),
      ],
    ),
  );
  return result ?? false;
}

/// Confirmation dialog before removing a room and its assigned devices.
Future<bool> confirmRemoveRoom(
  BuildContext context,
  RoomRecord room,
  int deviceCount,
) async {
  final detail = deviceCount == 0
      ? 'Delete room "${room.name}"?'
      : 'Delete room "${room.name}" and its $deviceCount assigned '
          'device${deviceCount == 1 ? '' : 's'}?';
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Delete room?'),
      content: Text(detail),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: LumisTheme.errRed),
          onPressed: () {
            LumisHaptics.destructive();
            Navigator.pop(ctx, true);
          },
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  return result ?? false;
}

/// Clean modal picker to move a device to another room (or create a new room
/// and move it in one step).
Future<void> showMoveDeviceDialog(
  BuildContext context, {
  required RoomController controller,
  required LightDevice device,
}) async {
  final movedTo = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 24),
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      title: Text('Move "${device.name}"'),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Choose a destination room',
              style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 13),
            ),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final room in controller.rooms) ...[
                    ListTile(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      selected: room.id == device.roomId,
                      selectedTileColor:
                          Theme.of(context).colorScheme.primary.withValues(alpha: 0.12),
                      leading: Icon(
                        room.id == device.roomId
                            ? Icons.check_circle
                            : Icons.meeting_room_outlined,
                        color: room.id == device.roomId
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                      title: Text(room.name),
                      subtitle: Text(
                        '${controller.devicesForRoom(room.id).length} devices',
                        style: const TextStyle(fontSize: 12),
                      ),
                      onTap: () => Navigator.pop(ctx, room.id),
                    ),
                  ],
                  const Divider(height: 16),
                  ListTile(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    leading: Icon(
                      Icons.add_circle_outline,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    title: const Text('New room & move here…'),
                    onTap: () => Navigator.pop(ctx, '__new__'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
      ],
    ),
  );

  if (movedTo == null) return;
  if (movedTo == '__new__') {
    if (!context.mounted) return;
    final newName = await showDialog<String>(
      context: context,
      builder: (_) => const _RoomEditorDialog(
        title: 'New Room',
        confirmLabel: 'Create & Move',
      ),
    );
    if (newName == null || newName.isEmpty) return;
    final created = await controller.addRoom(newName);
    await controller.moveDeviceToRoom(device.id, created.id);
    controller.selectRoom(created.id);
    LumisHaptics.confirm();
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Moved "${device.name}" to ${created.name}')),
      );
    }
    return;
  }

  if (movedTo != device.roomId) {
    final targetName = controller.rooms.firstWhere((r) => r.id == movedTo).name;
    await controller.moveDeviceToRoom(device.id, movedTo);
    LumisHaptics.confirm();
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Moved "${device.name}" to $targetName')),
      );
    }
  }
}
