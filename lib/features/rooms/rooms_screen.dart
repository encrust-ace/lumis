import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/haptics/lumis_haptics.dart';
import '../../core/models/color.dart';
import '../../core/models/device.dart';
import 'device_dialogs.dart';
import 'room_controller.dart';

const _quickSwatches = <RgbColor>[
  RgbColor.warmWhite,
  RgbColor.coolWhite,
  RgbColor(72, 180, 255),
  RgbColor(255, 130, 64),
  RgbColor(124, 224, 152),
  RgbColor(186, 128, 255),
];

class RoomsScreen extends StatelessWidget {
  const RoomsScreen({super.key, required this.controller});

  final RoomController controller;

  @override
  Widget build(BuildContext context) {
    final rooms = controller.rooms;
    final hasAnyDevices = controller.devices.isNotEmpty;

    if (rooms.isEmpty && !hasAnyDevices) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
                ),
                child: Icon(
                  Icons.meeting_room_outlined,
                  size: 30,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'No rooms or lights yet',
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Text(
                'Create a room, scan your LAN for WLED and WiZ lights, or add a device manually.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 22),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: () =>
                        showScanLanDialog(context, controller: controller),
                    icon: const Icon(Icons.wifi_find, size: 18),
                    label: const Text('Scan LAN'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () =>
                        showRoomEditorDialog(context, controller: controller),
                    icon: const Icon(
                      Icons.create_new_folder_outlined,
                      size: 18,
                    ),
                    label: const Text('Create Room'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () =>
                        showDeviceEditorDialog(context, controller: controller),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Add Device'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    final activeRoom = rooms.firstWhere(
      (r) => r.id == controller.selectedRoomId,
      orElse: () => rooms.first,
    );
    final devices = controller.devicesForRoom(activeRoom.id);
    final scenes = controller.scenesForRoom(activeRoom.id);
    final onCount = devices.where((d) => d.state.isOn).length;

    return RefreshIndicator(
      onRefresh: controller.probeAllDevices,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 24),
      children: [
        // Room tabs (also act as drop targets for dragging devices between rooms)
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final room in rooms) ...[
                _RoomTabChip(
                  room: room,
                  selected: room.id == activeRoom.id,
                  deviceCount: controller.devicesForRoom(room.id).length,
                  onTap: () {
                    LumisHaptics.tick();
                    controller.selectRoom(room.id);
                  },
                  onDeviceDropped: (deviceId) async {
                    LumisHaptics.confirm();
                    await controller.moveDeviceToRoom(deviceId, room.id);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Moved device to ${room.name}'),
                          duration: const Duration(seconds: 2),
                        ),
                      );
                    }
                  },
                ),
                const SizedBox(width: 8),
              ],
              ActionChip(
                avatar: const Icon(Icons.add, size: 16),
                label: const Text('Room'),
                onPressed: () =>
                    showRoomEditorDialog(context, controller: controller),
                side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Active room summary header card
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        activeRoom.name,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        devices.isEmpty
                            ? 'Empty room · add or move lights here'
                            : '$onCount of ${devices.length} on'
                                  '${rooms.length > 1 ? ' · drag handle or ⋮ to move' : ''}',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                if (devices.isNotEmpty)
                  Switch(
                    value: onCount > 0,
                    onChanged: (v) {
                      LumisHaptics.toggle();
                      controller.setRoomPower(activeRoom.id, v);
                    },
                  ),
                PopupMenuButton<String>(
                  icon: Icon(
                    Icons.more_vert,
                    size: 18,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                  onSelected: (action) async {
                    if (action == 'rename') {
                      await showRoomEditorDialog(
                        context,
                        controller: controller,
                        existing: activeRoom,
                      );
                    } else if (action == 'add_room') {
                      await showRoomEditorDialog(
                        context,
                        controller: controller,
                      );
                    } else if (action == 'add_device') {
                      await showDeviceEditorDialog(
                        context,
                        controller: controller,
                      );
                    } else if (action == 'delete') {
                      final ok = await confirmRemoveRoom(
                        context,
                        activeRoom,
                        devices.length,
                      );
                      if (ok) {
                        await controller.removeRoom(activeRoom.id);
                      }
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: 'add_device',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.add, size: 18),
                        title: Text('Add light to room'),
                      ),
                    ),
                    PopupMenuItem(
                      value: 'rename',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.edit_outlined, size: 18),
                        title: Text('Rename room'),
                      ),
                    ),
                    PopupMenuItem(
                      value: 'add_room',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          Icons.create_new_folder_outlined,
                          size: 18,
                        ),
                        title: Text('Create new room'),
                      ),
                    ),
                    PopupMenuDivider(),
                    PopupMenuItem(
                      value: 'delete',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          Icons.delete_outline,
                          size: 18,
                          color: LumisTheme.errRed,
                        ),
                        title: Text(
                          'Delete room',
                          style: TextStyle(color: LumisTheme.errRed),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),

        // Quick local scenes
        if (scenes.isNotEmpty) ...[
          Text(
            'SCENES',
            style: Theme.of(context).textTheme.labelSmall
                ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant, letterSpacing: 1.2),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final scene in scenes)
                ActionChip(
                  avatar: CircleAvatar(
                    backgroundColor: Color.fromARGB(
                      255,
                      scene.color.r,
                      scene.color.g,
                      scene.color.b,
                    ),
                    radius: 7,
                  ),
                  label: Text(scene.name),
                  onPressed: () {
                    LumisHaptics.confirm();
                    controller.applyScene(scene);
                  },
                  side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
                ),
            ],
          ),
          const SizedBox(height: 20),
        ],

        // Devices section header
        Row(
          children: [
            Text(
              'LIGHTS (${devices.length})',
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant, letterSpacing: 1.2),
            ),
            const Spacer(),
            TextButton.icon(
              onPressed: controller.probeAllDevices,
              icon: const Icon(Icons.radar, size: 16),
              label: const Text('Probe'),
            ),
            const SizedBox(width: 4),
            TextButton.icon(
              onPressed: () =>
                  showDeviceEditorDialog(context, controller: controller),
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Add LED'),
            ),
          ],
        ),
        const SizedBox(height: 8),

        if (devices.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  Text(
                    'No lights in this room yet.',
                    style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: () =>
                            showScanLanDialog(context, controller: controller),
                        icon: const Icon(Icons.wifi_find, size: 16),
                        label: const Text('Scan LAN'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => showDeviceEditorDialog(
                          context,
                          controller: controller,
                        ),
                        icon: const Icon(Icons.add, size: 16),
                        label: const Text('Add manually'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          )
        else
          for (final device in devices) ...[
            _DeviceTile(
              device: device,
              controller: controller,
              canMove: controller.rooms.length > 1,
            ),
            const SizedBox(height: 12),
          ],
      ],
      ),
    );
  }
}

class _RoomTabChip extends StatelessWidget {
  const _RoomTabChip({
    required this.room,
    required this.selected,
    required this.deviceCount,
    required this.onTap,
    required this.onDeviceDropped,
  });

  final RoomRecord room;
  final bool selected;
  final int deviceCount;
  final VoidCallback onTap;
  final Future<void> Function(String deviceId) onDeviceDropped;

  @override
  Widget build(BuildContext context) {
    return DragTarget<String>(
      onWillAcceptWithDetails: (details) => true,
      onAcceptWithDetails: (details) => onDeviceDropped(details.data),
      builder: (context, candidateData, _) {
        final hovering = candidateData.isNotEmpty;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: hovering
                ? Border.all(color: Theme.of(context).colorScheme.primary, width: 2)
                : null,
          ),
          child: ChoiceChip(
            label: Text(
              deviceCount > 0 ? '${room.name} ($deviceCount)' : room.name,
            ),
            selected: selected || hovering,
            onSelected: (_) => onTap(),
            showCheckmark: false,
            side: BorderSide(
              color: hovering ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
        );
      },
    );
  }
}

class _DeviceTile extends StatelessWidget {
  const _DeviceTile({
    required this.device,
    required this.controller,
    required this.canMove,
  });

  final LightDevice device;
  final RoomController controller;
  final bool canMove;

  @override
  Widget build(BuildContext context) {
    final c = device.state.color;
    final swatch = Color.fromARGB(255, c.r, c.g, c.b);
    final isOn = device.state.isOn;

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 12, 6, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                // Tactile drag handle to drop straight onto any room tab above
                Draggable<String>(
                  data: device.id,
                  onDragStarted: LumisHaptics.grab,
                  feedback: Material(
                    color: Colors.transparent,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Theme.of(context).colorScheme.primary),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.4),
                            blurRadius: 12,
                          ),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            device.capabilities.pixelCount > 1
                                ? Icons.linear_scale
                                : Icons.lightbulb_outline,
                            size: 16,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            device.name,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.onSurface,
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                    child: Tooltip(
                      message: 'Drag onto a room tab to move',
                      child: Icon(
                        Icons.drag_indicator,
                        size: 18,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isOn
                        ? swatch.withValues(alpha: 0.25)
                        : Theme.of(context).colorScheme.surfaceContainerHigh,
                    border: Border.all(
                      color: isOn ? swatch : Theme.of(context).colorScheme.outlineVariant,
                      width: 1.5,
                    ),
                  ),
                  child: Icon(
                    device.capabilities.pixelCount > 1
                        ? Icons.linear_scale
                        : Icons.lightbulb_outline,
                    size: 18,
                    color: isOn ? swatch : Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        device.name,
                        style: Theme.of(context).textTheme.titleSmall
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${device.protocol.name.toUpperCase()} · ${device.host}'
                        '${device.capabilities.supportsDdp ? ' · ${device.capabilities.pixelCount}px DDP' : ''}',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: isOn,
                  onChanged: (v) {
                    LumisHaptics.toggle();
                    controller.togglePower(device.id, v);
                  },
                ),
                PopupMenuButton<String>(
                  icon: Icon(
                    Icons.more_vert,
                    size: 18,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                  onSelected: (action) async {
                    if (action == 'move') {
                      await showMoveDeviceDialog(
                        context,
                        controller: controller,
                        device: device,
                      );
                    } else if (action == 'edit') {
                      await showDeviceEditorDialog(
                        context,
                        controller: controller,
                        existing: device,
                      );
                    } else if (action == 'remove') {
                      final confirmed = await confirmRemoveDevice(
                        context,
                        device,
                      );
                      if (confirmed) {
                        await controller.removeDevice(device.id);
                      }
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: 'move',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.drive_file_move_outlined, size: 18),
                        title: Text('Move to room…'),
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'edit',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.edit_outlined, size: 18),
                        title: Text('Edit'),
                      ),
                    ),
                    const PopupMenuDivider(),
                    const PopupMenuItem(
                      value: 'remove',
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          Icons.delete_outline,
                          size: 18,
                          color: LumisTheme.errRed,
                        ),
                        title: Text(
                          'Remove',
                          style: TextStyle(color: LumisTheme.errRed),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.only(left: 28, right: 6),
              child: Row(
                children: [
                  ReachabilityBadge(
                    status: device.reachability,
                    rttMs: device.lastRttMs,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Slider(
                      value: device.state.brightness.toDouble(),
                      min: 0,
                      max: 255,
                      onChanged: isOn
                          ? (v) {
                              final rounded = v.round();
                              LumisHaptics.brightnessDetent(rounded);
                              controller.setBrightness(device.id, rounded);
                            }
                          : null,
                    ),
                  ),
                  SizedBox(
                    width: 36,
                    child: Text(
                      '${(device.state.brightness / 255 * 100).round()}%',
                      textAlign: TextAlign.right,
                      style: Theme.of(context).textTheme.labelSmall
                          ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
            ),
            if (device.capabilities.supportsRgb) ...[
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.only(left: 28),
                child: Row(
                  children: [
                    for (final color in _quickSwatches) ...[
                      InkWell(
                        onTap: () {
                          LumisHaptics.tick();
                          controller.setColor(device.id, color);
                        },
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Color.fromARGB(
                              255,
                              color.r,
                              color.g,
                              color.b,
                            ),
                            border: Border.all(
                              color: device.state.color == color
                                  ? Colors.white
                                  : Colors.transparent,
                              width: 2,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                  ],
                ),
              ),
            ],
            if (device.protocol == LightProtocol.wled ||
                device.protocol == LightProtocol.wiz) ...[
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.only(left: 28, right: 6),
                child: _DeviceEffectRow(
                  device: device,
                  controller: controller,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _DeviceEffectRow extends StatelessWidget {
  const _DeviceEffectRow({
    required this.device,
    required this.controller,
  });

  final LightDevice device;
  final RoomController controller;

  @override
  Widget build(BuildContext context) {
    final isWiz = device.protocol == LightProtocol.wiz;
    final effects = controller.effectsForDevice(device);
    final loading = controller.isLoadingEffects(device.id);
    final selectedId = isWiz ? device.state.presetId : device.state.effectId;

    if (!isWiz && effects.isEmpty) {
      return Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          onPressed: loading
              ? null
              : () {
                  LumisHaptics.tick();
                  controller.fetchEffectsForDevice(device);
                },
          icon: loading
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.auto_awesome_outlined, size: 16),
          label: Text(loading ? 'Loading effects…' : 'Load WLED effects'),
        ),
      );
    }

    return Row(
      children: [
        Expanded(
          child: DropdownMenu<int>(
            initialSelection:
                (selectedId != null && effects.containsKey(selectedId))
                    ? selectedId
                    : null,
            expandedInsets: EdgeInsets.zero,
            menuHeight: 280,
            label: Text(isWiz ? 'WiZ Scene' : 'WLED Effect'),
            dropdownMenuEntries: [
              for (final entry in effects.entries)
                DropdownMenuEntry<int>(
                  value: entry.key,
                  label: entry.value,
                ),
            ],
            onSelected: (id) {
              if (id == null) return;
              LumisHaptics.tick();
              controller.setDeviceEffect(device, id);
            },
          ),
        ),
        if (!isWiz) ...[
          const SizedBox(width: 6),
          IconButton(
            tooltip: 'Refresh effects from WLED',
            onPressed: loading
                ? null
                : () {
                    LumisHaptics.tick();
                    controller.fetchEffectsForDevice(device);
                  },
            icon: loading
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh, size: 18),
          ),
        ],
      ],
    );
  }
}

class ReachabilityBadge extends StatelessWidget {
  const ReachabilityBadge({super.key, required this.status, this.rttMs});

  final ReachabilityStatus status;
  final int? rttMs;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (status) {
      ReachabilityStatus.reachable => ('Reachable', LumisTheme.okGreen),
      ReachabilityStatus.lanOnly => ('LAN-only', LumisTheme.lanBlue),
      ReachabilityStatus.timeout => ('Timeout', LumisTheme.warnAmber),
      ReachabilityStatus.offline => ('Offline', LumisTheme.errRed),
      ReachabilityStatus.unknown => ('Unknown', Theme.of(context).colorScheme.onSurfaceVariant),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(
            rttMs != null && status != ReachabilityStatus.timeout
                ? '$label · ${rttMs}ms'
                : label,
            style: Theme.of(context).textTheme.labelSmall
                ?.copyWith(color: color, fontWeight: FontWeight.w500),
          ),
        ],
      ),
    );
  }
}
