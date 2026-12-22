import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/haptics/lumis_haptics.dart';
import '../../core/models/device.dart';
import 'room_controller.dart';

/// Opens a dialog to create or rename a room.
Future<void> showRoomEditorDialog(
  BuildContext context, {
  required RoomController controller,
  RoomRecord? existing,
}) async {
  final textCtrl = TextEditingController(text: existing?.name ?? '');
  final result = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: LumisTheme.surface,
      title: Text(existing == null ? 'Add Room' : 'Rename Room'),
      content: TextField(
        controller: textCtrl,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: 'Room name',
          hintText: 'e.g. Desk, Living Room, Bedroom',
        ),
        onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, textCtrl.text.trim()),
          child: Text(existing == null ? 'Add' : 'Save'),
        ),
      ],
    ),
  );
  textCtrl.dispose();
  if (result == null || result.isEmpty) return;
  if (existing == null) {
    await controller.addRoom(result);
  } else {
    await controller.renameRoom(existing.id, result);
  }
}

/// Opens a dialog to add a new device or edit an existing one.
Future<void> showDeviceEditorDialog(
  BuildContext context, {
  required RoomController controller,
  LightDevice? existing,
}) async {
  final isEditing = existing != null;
  final nameCtrl = TextEditingController(text: existing?.name ?? '');
  final hostCtrl = TextEditingController(text: existing?.host ?? '');
  final portCtrl = TextEditingController(
    text: existing?.port?.toString() ?? '',
  );
  final pixelsCtrl = TextEditingController(
    text: (existing?.capabilities.pixelCount ?? 60).toString(),
  );
  final macCtrl = TextEditingController(text: existing?.macAddress ?? '');
  final haCtrl = TextEditingController(text: existing?.haEntityId ?? '');
  final newRoomCtrl = TextEditingController();

  var protocol = existing?.protocol ?? LightProtocol.wled;
  if (protocol == LightProtocol.mock) protocol = LightProtocol.wled;

  final rooms = controller.rooms;
  var roomId =
      existing?.roomId ??
      (controller.selectedRoomId.isNotEmpty
          ? controller.selectedRoomId
          : (rooms.isNotEmpty ? rooms.first.id : '__new__'));
  var streaming =
      existing?.streamingEnabled ?? (protocol == LightProtocol.wled);
  var supportsCct =
      existing?.capabilities.supportsCct ?? (protocol != LightProtocol.wled);
  String? errorText;

  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        final isWled = protocol == LightProtocol.wled;
        final defaultPort = switch (protocol) {
          LightProtocol.wiz => 38899,
          _ => 80,
        };

        Future<void> save() async {
          final host = hostCtrl.text.trim();
          final name = nameCtrl.text.trim();
          if (host.isEmpty) {
            setState(() => errorText = 'IP address or hostname is required.');
            return;
          }
          if (name.isEmpty) {
            setState(() => errorText = 'Device name is required.');
            return;
          }

          var targetRoomId = roomId;
          if (targetRoomId == '__new__') {
            final rName = newRoomCtrl.text.trim();
            final created = await controller.addRoom(
              rName.isEmpty ? 'General' : rName,
            );
            targetRoomId = created.id;
          }

          final parsedPort = int.tryParse(portCtrl.text.trim());
          final parsedPixels = (int.tryParse(pixelsCtrl.text.trim()) ?? 1)
              .clamp(1, 5000);
          final mac = macCtrl.text.trim().isEmpty ? null : macCtrl.text.trim();
          final ha = haCtrl.text.trim().isEmpty ? null : haCtrl.text.trim();

          final id =
              existing?.id ??
              '${protocol.name}_${host.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_')}';

          final device = LightDevice(
            id: id,
            name: name,
            roomId: targetRoomId,
            protocol: protocol,
            host: host,
            port: parsedPort,
            macAddress: mac,
            haEntityId: ha,
            streamingEnabled: isWled ? streaming : false,
            reachability: existing?.reachability ?? ReachabilityStatus.unknown,
            lastRttMs: existing?.lastRttMs,
            lastSeenAt: existing?.lastSeenAt,
            state: existing?.state ?? const LightState(),
            capabilities: DeviceCapabilities(
              supportsRgb: true,
              supportsCct: supportsCct,
              supportsBrightness: true,
              supportsEffects: isWled,
              supportsDdp: isWled,
              pixelCount: isWled ? parsedPixels : 1,
            ),
          );

          if (isEditing) {
            await controller.updateDevice(device);
          } else {
            await controller.addDevice(device);
          }
          LumisHaptics.confirm();
          if (ctx.mounted) Navigator.pop(ctx);
        }

        return AlertDialog(
          backgroundColor: LumisTheme.surface,
          title: Text(isEditing ? 'Edit Device' : 'Add Device'),
          content: SizedBox(
            width: 400,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Name',
                      hintText: 'e.g. Desk Strip',
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Protocol',
                    style: Theme.of(ctx).textTheme.labelMedium
                        ?.copyWith(color: LumisTheme.textMuted),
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
                    selected: {protocol},
                    onSelectionChanged: (selection) {
                      final v = selection.first;
                      setState(() {
                        protocol = v;
                        if (v == LightProtocol.wled) {
                          streaming = true;
                          supportsCct = false;
                        } else {
                          streaming = false;
                          supportsCct = true;
                        }
                      });
                    },
                  ),
                  const SizedBox(height: 16),
                  DropdownMenu<String>(
                    initialSelection: roomId,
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
                      if (v != null) setState(() => roomId = v);
                    },
                  ),
                  if (roomId == '__new__') ...[
                    const SizedBox(height: 8),
                    TextField(
                      controller: newRoomCtrl,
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
                          controller: hostCtrl,
                          decoration: const InputDecoration(
                            labelText: 'IP / Hostname',
                            hintText: '192.168.1.41',
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: portCtrl,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: 'Port',
                            hintText: '$defaultPort',
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (isWled) ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: pixelsCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'LED pixel count',
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Enable DDP streaming'),
                      value: streaming,
                      onChanged: (v) => setState(() => streaming = v),
                    ),
                  ],
                  const SizedBox(height: 8),
                  TextField(
                    controller: macCtrl,
                    decoration: const InputDecoration(
                      labelText: 'MAC address (optional)',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: haCtrl,
                    decoration: const InputDecoration(
                      labelText: 'HA entity ID (optional)',
                      hintText: 'light.desk_strip',
                    ),
                  ),
                  if (errorText != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      errorText!,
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
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: save,
              child: Text(isEditing ? 'Save' : 'Add'),
            ),
          ],
        );
      },
    ),
  );

  nameCtrl.dispose();
  hostCtrl.dispose();
  portCtrl.dispose();
  pixelsCtrl.dispose();
  macCtrl.dispose();
  haCtrl.dispose();
  newRoomCtrl.dispose();
}

/// Scans the local LAN for WiZ bulbs (UDP :38899) and WLED strips (HTTP `/json/info`).
Future<void> showScanLanDialog(
  BuildContext context, {
  required RoomController controller,
}) async {
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => _ScanLanDialog(controller: controller),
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
      backgroundColor: LumisTheme.surface,
      title: const Text('Scan Local Network'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _stage,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: LumisTheme.textMuted),
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(value: _scanning ? _progress : 1),
            const SizedBox(height: 16),
            if (_found.isEmpty && !_scanning)
              const Text(
                'You can also add WLED, WiZ, or ESPHome devices manually by IP.',
                style: TextStyle(color: LumisTheme.textMuted, fontSize: 13),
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
          TextButton(onPressed: _startScan, child: const Text('Rescan')),
        if (remaining.length > 1)
          TextButton(onPressed: _addAll, child: const Text('Add all')),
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
      backgroundColor: LumisTheme.surface,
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
      backgroundColor: LumisTheme.surface,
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
      backgroundColor: LumisTheme.surface,
      title: Text('Move "${device.name}"'),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Choose a destination room',
              style: TextStyle(color: LumisTheme.textMuted, fontSize: 13),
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
                      selectedTileColor: LumisTheme.accent.withValues(
                        alpha: 0.12,
                      ),
                      leading: Icon(
                        room.id == device.roomId
                            ? Icons.check_circle
                            : Icons.meeting_room_outlined,
                        color: room.id == device.roomId
                            ? LumisTheme.accent
                            : LumisTheme.textMuted,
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
                    leading: const Icon(
                      Icons.add_circle_outline,
                      color: LumisTheme.accent,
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
    final textCtrl = TextEditingController();
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: LumisTheme.surface,
        title: const Text('New Room'),
        content: TextField(
          controller: textCtrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Room name',
            hintText: 'e.g. Studio',
          ),
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, textCtrl.text.trim()),
            child: const Text('Create & Move'),
          ),
        ],
      ),
    );
    textCtrl.dispose();
    if (newName == null || newName.isEmpty) return;
    final created = await controller.addRoom(newName);
    await controller.moveDeviceToRoom(device.id, created.id);
    controller.selectRoom(created.id);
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
