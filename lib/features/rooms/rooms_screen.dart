import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/models/color.dart';
import '../../core/models/device.dart';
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
    if (rooms.isEmpty) {
      return const Center(child: Text('No rooms registered locally.'));
    }
    final activeRoomId = controller.selectedRoomId;
    final devices = controller.devicesForRoom(activeRoomId);
    final scenes = controller.scenesForRoom(activeRoomId);

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      children: [
        // Room selector tabs
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final room in rooms) ...[
                ChoiceChip(
                  label: Text(room.name),
                  selected: room.id == activeRoomId,
                  onSelected: (_) => controller.selectRoom(room.id),
                  showCheckmark: false,
                  side: const BorderSide(color: LumisTheme.border),
                ),
                const SizedBox(width: 8),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Quick local scenes
        if (scenes.isNotEmpty) ...[
          Text(
            'SCENES',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: LumisTheme.textMuted,
                  letterSpacing: 1.2,
                ),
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
                  onPressed: () => controller.applyScene(scene),
                  side: const BorderSide(color: LumisTheme.border),
                ),
            ],
          ),
          const SizedBox(height: 20),
        ],

        // Devices header + refresh probe
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'LIGHTS (${devices.length})',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: LumisTheme.textMuted,
                    letterSpacing: 1.2,
                  ),
            ),
            TextButton.icon(
              onPressed: controller.probeAllDevices,
              icon: const Icon(Icons.radar, size: 16),
              label: const Text('Probe LAN'),
            ),
          ],
        ),
        const SizedBox(height: 8),

        for (final device in devices) ...[
          _DeviceTile(device: device, controller: controller),
          const SizedBox(height: 12),
        ],
      ],
    );
  }
}

class _DeviceTile extends StatelessWidget {
  const _DeviceTile({required this.device, required this.controller});

  final LightDevice device;
  final RoomController controller;

  @override
  Widget build(BuildContext context) {
    final c = device.state.color;
    final swatch = Color.fromARGB(255, c.r, c.g, c.b);
    final isOn = device.state.isOn;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isOn
                        ? swatch.withValues(alpha: 0.25)
                        : LumisTheme.surfaceHigh,
                    border: Border.all(
                      color: isOn ? swatch : LumisTheme.border,
                      width: 1.5,
                    ),
                  ),
                  child: Icon(
                    device.capabilities.pixelCount > 1
                        ? Icons.linear_scale
                        : Icons.lightbulb_outline,
                    size: 18,
                    color: isOn ? swatch : LumisTheme.textMuted,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        device.name,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${device.protocol.name.toUpperCase()} · ${device.host}'
                        '${device.capabilities.supportsDdp ? ' · ${device.capabilities.pixelCount}px DDP' : ''}',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: LumisTheme.textMuted,
                            ),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: isOn,
                  onChanged: (v) => controller.togglePower(device.id, v),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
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
                        ? (v) => controller.setBrightness(device.id, v.round())
                        : null,
                  ),
                ),
                SizedBox(
                  width: 36,
                  child: Text(
                    '${(device.state.brightness / 255 * 100).round()}%',
                    textAlign: TextAlign.right,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: LumisTheme.textMuted,
                        ),
                  ),
                ),
              ],
            ),
            if (device.capabilities.supportsRgb) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  for (final color in _quickSwatches) ...[
                    InkWell(
                      onTap: () => controller.setColor(device.id, color),
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Color.fromARGB(255, color.r, color.g, color.b),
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
            ],
          ],
        ),
      ),
    );
  }
}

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
    final (label, color) = switch (status) {
      ReachabilityStatus.reachable => ('Reachable', LumisTheme.okGreen),
      ReachabilityStatus.lanOnly => ('LAN-only', LumisTheme.lanBlue),
      ReachabilityStatus.timeout => ('Timeout', LumisTheme.warnAmber),
      ReachabilityStatus.offline => ('Offline', LumisTheme.errRed),
      ReachabilityStatus.unknown => ('Unknown', LumisTheme.textMuted),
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
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w500,
                ),
          ),
        ],
      ),
    );
  }
}
