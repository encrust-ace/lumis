import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/engine/engine_protocol.dart';
import '../../core/haptics/lumis_haptics.dart';
import '../../core/models/color.dart';
import '../../core/models/device.dart';
import '../../core/models/scene.dart';
import '../rooms/room_controller.dart';
import '../rooms/rooms_screen.dart';

const _effectColors = <RgbColor>[
  RgbColor(72, 180, 255),
  RgbColor(255, 118, 72),
  RgbColor(96, 232, 168),
  RgbColor(196, 128, 255),
  RgbColor(255, 206, 108),
];

class EffectsScreen extends StatelessWidget {
  const EffectsScreen({super.key, required this.controller});

  final RoomController controller;

  String _roomNameFor(String roomId) {
    for (final r in controller.rooms) {
      if (r.id == roomId) return r.name;
    }
    return 'Unassigned';
  }

  @override
  Widget build(BuildContext context) {
    final allDdpDevices = controller.devices
        .where((d) => d.capabilities.supportsDdp)
        .toList(growable: false);
    final activeTargets = allDdpDevices
        .where((d) => d.streamingEnabled)
        .toList(growable: false);

    return ValueListenableBuilder<EngineTelemetry>(
      valueListenable: controller.engine.telemetry,
      builder: (context, telemetry, _) {
        final sendingLive =
            telemetry.running &&
            controller.liveUdpEnabled &&
            activeTargets.isNotEmpty;

        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
          children: [
            // 1. Live preview + crystal-clear target status
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Audio-Reactive Stream',
                                style: Theme.of(context)
                                    .textTheme
                                    .titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                telemetry.running
                                    ? '${telemetry.actualFps.toStringAsFixed(1)} FPS · '
                                          '${telemetry.packetsPerSecond.toStringAsFixed(0)} pkt/s'
                                    : 'Idle · preview ready',
                                style: Theme.of(context)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(color: LumisTheme.textMuted),
                              ),
                            ],
                          ),
                        ),
                        FilledButton.tonalIcon(
                          onPressed: () {
                            LumisHaptics.toggle();
                            if (telemetry.running) {
                              controller.engine.stop();
                            } else {
                              controller.engine.start();
                            }
                          },
                          icon: Icon(
                            telemetry.running ? Icons.stop : Icons.play_arrow,
                            size: 18,
                          ),
                          label: Text(telemetry.running ? 'Stop' : 'Start'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    _StatusBanner(
                      color: sendingLive
                          ? LumisTheme.okGreen
                          : (activeTargets.isEmpty
                                ? LumisTheme.warnAmber
                                : LumisTheme.lanBlue),
                      icon: sendingLive
                          ? Icons.cast_connected
                          : (activeTargets.isEmpty
                                ? Icons.info_outline
                                : Icons.visibility_outlined),
                      label: sendingLive
                          ? 'Streaming live DDP to ${activeTargets.length} '
                                'device${activeTargets.length == 1 ? '' : 's'}'
                          : activeTargets.isEmpty
                          ? 'No DDP target selected — preview only'
                          : controller.liveUdpEnabled
                          ? 'Ready for ${activeTargets.length} '
                                'device${activeTargets.length == 1 ? '' : 's'} (press Start)'
                          : 'Preview only · ${activeTargets.length} '
                                'target${activeTargets.length == 1 ? '' : 's'} selected (live UDP off)',
                    ),
                    const SizedBox(height: 14),
                    _StripPreviewBar(rgb: telemetry.previewRgb),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        _MiniMeter(label: 'Energy', value: telemetry.energy),
                        const SizedBox(width: 12),
                        _MiniMeter(label: 'Beat', value: telemetry.beat),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            // 2. Audio source & Auto Gain (AGC) / Manual Boost / Noise Gate
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          'AUDIO INPUT & GAIN',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: LumisTheme.textMuted,
                                letterSpacing: 1.2,
                              ),
                        ),
                        const Spacer(),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: LumisTheme.surfaceHigh,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: LumisTheme.border),
                          ),
                          child: Text(
                            'Gain ${telemetry.appliedGain.toStringAsFixed(2)}×',
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(
                                  color: LumisTheme.accent,
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Icon(
                          controller.audioInputMode == AudioInputMode.liveMic
                              ? Icons.mic_none
                              : Icons.graphic_eq,
                          size: 18,
                          color: LumisTheme.textMuted,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                telemetry.audioSourceName,
                                style: Theme.of(context).textTheme.bodyMedium
                                    ?.copyWith(fontWeight: FontWeight.w500),
                              ),
                              Text(
                                controller.audioInputMode ==
                                        AudioInputMode.liveMic
                                    ? 'Android: asks mic permission when you press Start'
                                    : 'Using synthetic 120 BPM preview signal',
                                style: const TextStyle(
                                  color: LumisTheme.textMuted,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    SegmentedButton<AudioInputMode>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(
                          value: AudioInputMode.liveMic,
                          icon: Icon(Icons.mic, size: 16),
                          label: Text('Live Mic'),
                        ),
                        ButtonSegment(
                          value: AudioInputMode.synthetic,
                          icon: Icon(Icons.waves, size: 16),
                          label: Text('Test Signal'),
                        ),
                      ],
                      selected: {controller.audioInputMode},
                      onSelectionChanged: (sel) {
                        LumisHaptics.tick();
                        controller.setAudioInputMode(sel.first);
                      },
                    ),
                    ValueListenableBuilder<String?>(
                      valueListenable: controller.engine.micStatusMessage,
                      builder: (_, message, _) {
                        if (message == null) return const SizedBox.shrink();
                        return Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Text(
                            message,
                            style: const TextStyle(
                              color: LumisTheme.warnAmber,
                              fontSize: 12,
                            ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 14),
                    SegmentedButton<GainMode>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(
                          value: GainMode.auto,
                          icon: Icon(Icons.auto_fix_high, size: 16),
                          label: Text('Auto Boost (AGC)'),
                        ),
                        ButtonSegment(
                          value: GainMode.manual,
                          icon: Icon(Icons.tune, size: 16),
                          label: Text('Manual'),
                        ),
                      ],
                      selected: {controller.gainMode},
                      onSelectionChanged: (sel) {
                        LumisHaptics.tick();
                        controller.setGainMode(sel.first);
                      },
                    ),
                    const SizedBox(height: 8),
                    Text(
                      controller.gainMode == GainMode.auto
                          ? 'Recommended: automatically boosts quiet songs and keeps loud drops from clipping.'
                          : 'Fixed sensitivity multiplier applied before effects render.',
                      style: const TextStyle(
                        color: LumisTheme.textMuted,
                        fontSize: 12,
                      ),
                    ),
                    if (controller.gainMode == GainMode.manual) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          const SizedBox(
                            width: 84,
                            child: Text(
                              'Boost',
                              style: TextStyle(
                                color: LumisTheme.textMuted,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          Expanded(
                            child: Slider(
                              value: controller.manualGain,
                              min: 0.2,
                              max: 4.0,
                              onChanged: controller.setManualGain,
                            ),
                          ),
                          SizedBox(
                            width: 44,
                            child: Text(
                              '${controller.manualGain.toStringAsFixed(1)}×',
                              textAlign: TextAlign.right,
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        const SizedBox(
                          width: 84,
                          child: Text(
                            'Noise gate',
                            style: TextStyle(
                              color: LumisTheme.textMuted,
                              fontSize: 13,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Slider(
                            value: controller.noiseGate,
                            min: 0.0,
                            max: 0.35,
                            onChanged: controller.setNoiseGate,
                          ),
                        ),
                        SizedBox(
                          width: 44,
                          child: Text(
                            '${(controller.noiseGate * 100).round()}%',
                            textAlign: TextAlign.right,
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            // 3. Effect mode, color, FPS & live UDP toggle
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'EFFECT & PACING',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: LumisTheme.textMuted,
                        letterSpacing: 1.2,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final mode in EffectMode.values)
                          ChoiceChip(
                            label: Text(mode.label),
                            selected: controller.activeEffect == mode,
                            onSelected: (_) {
                              LumisHaptics.tick();
                              controller.setEffectMode(mode);
                            },
                            showCheckmark: false,
                            side: const BorderSide(color: LumisTheme.border),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Text(
                          'Primary Color',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: LumisTheme.textMuted),
                        ),
                        const Spacer(),
                        for (final c in _effectColors) ...[
                          InkWell(
                            onTap: () {
                              LumisHaptics.tick();
                              controller.setEffectColor(c);
                            },
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              width: 22,
                              height: 22,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: Color.fromARGB(255, c.r, c.g, c.b),
                                border: Border.all(
                                  color: controller.effectColor == c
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
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        SizedBox(
                          width: 90,
                          child: Text(
                            'Target FPS',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: LumisTheme.textMuted),
                          ),
                        ),
                        Expanded(
                          child: Slider(
                            value: controller.targetFps.toDouble(),
                            min: 20,
                            max: 60,
                            divisions: 8,
                            onChanged: (v) {
                              final fps = v.round();
                              LumisHaptics.fpsDetent(fps);
                              controller.setTargetFps(fps);
                            },
                          ),
                        ),
                        SizedBox(
                          width: 48,
                          child: Text(
                            '${controller.targetFps} FPS',
                            textAlign: TextAlign.right,
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                        ),
                      ],
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Dispatch live UDP/DDP packets'),
                      subtitle: const Text(
                        'Disable to preview safely without hitting LAN strips',
                      ),
                      value: controller.liveUdpEnabled,
                      onChanged: (v) {
                        LumisHaptics.toggle();
                        controller.setLiveUdpEnabled(v);
                      },
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            // 4. Target devices receiving this effect
            Row(
              children: [
                Text(
                  'TARGET DEVICES (${activeTargets.length}/${allDdpDevices.length})',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: LumisTheme.textMuted,
                    letterSpacing: 1.2,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (allDdpDevices.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'No DDP-capable strips added yet. Add a WLED device in Rooms to stream real-time effects to it (WiZ/ESPHome bulbs use static control only).',
                    style: TextStyle(color: LumisTheme.textMuted, fontSize: 13),
                  ),
                ),
              )
            else
              for (final d in allDdpDevices) ...[
                _TargetDeviceCard(
                  device: d,
                  roomName: _roomNameFor(d.roomId),
                  onToggle: (v) {
                    LumisHaptics.toggle();
                    controller.toggleStreamingForDevice(d.id, v);
                  },
                ),
                const SizedBox(height: 8),
              ],
          ],
        );
      },
    );
  }
}

class _StatusBanner extends StatelessWidget {
  const _StatusBanner({
    required this.color,
    required this.icon,
    required this.label,
  });

  final Color color;
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: color,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TargetDeviceCard extends StatelessWidget {
  const _TargetDeviceCard({
    required this.device,
    required this.roomName,
    required this.onToggle,
  });

  final LightDevice device;
  final String roomName;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: SwitchListTile(
        value: device.streamingEnabled,
        onChanged: onToggle,
        title: Text(device.name),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '$roomName · ${device.host}:${device.ddpPort} · ${device.capabilities.pixelCount}px',
              ),
              ReachabilityBadge(
                status: device.reachability,
                rttMs: device.lastRttMs,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StripPreviewBar extends StatelessWidget {
  const _StripPreviewBar({required this.rgb});

  final Uint8List rgb;

  @override
  Widget build(BuildContext context) {
    final pixels = rgb.length ~/ 3;
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Container(
        height: 28,
        color: LumisTheme.bg,
        child: Row(
          children: [
            for (var i = 0; i < pixels; i++)
              Expanded(
                child: Container(
                  color: Color.fromARGB(
                    255,
                    rgb[i * 3],
                    rgb[i * 3 + 1],
                    rgb[i * 3 + 2],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _MiniMeter extends StatelessWidget {
  const _MiniMeter({required this.label, required this.value});

  final String label;
  final double value;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$label ${(value * 100).round()}%',
            style: Theme.of(context)
                .textTheme
                .labelSmall
                ?.copyWith(color: LumisTheme.textMuted),
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: value.clamp(0.0, 1.0),
              minHeight: 6,
              backgroundColor: LumisTheme.surfaceHigh,
            ),
          ),
        ],
      ),
    );
  }
}
