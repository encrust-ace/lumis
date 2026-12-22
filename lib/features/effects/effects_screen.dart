import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/engine/engine_protocol.dart';
import '../../core/haptics/lumis_haptics.dart';
import '../../core/models/color.dart';
import '../../core/models/scene.dart';
import '../rooms/room_controller.dart';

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

  @override
  Widget build(BuildContext context) {
    final targets = controller.devices
        .where((d) => d.capabilities.supportsDdp)
        .toList(growable: false);

    return ValueListenableBuilder<EngineTelemetry>(
      valueListenable: controller.engine.telemetry,
      builder: (context, telemetry, _) {
        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          children: [
            // Live LED strip preview rendered from Isolate telemetry
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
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
                                  : 'Idle · Synthetic source ready',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(color: LumisTheme.textMuted),
                            ),
                          ],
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
                    const SizedBox(height: 16),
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

            // Effect selector
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'EFFECT MODE',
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
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: LumisTheme.textMuted,
                              ),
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
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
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

            // DDP targets
            Text(
              'DDP TARGETS',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: LumisTheme.textMuted,
                    letterSpacing: 1.2,
                  ),
            ),
            const SizedBox(height: 8),
            for (final d in targets) ...[
              Card(
                child: CheckboxListTile(
                  value: d.streamingEnabled,
                  onChanged: (v) {
                    LumisHaptics.toggle();
                    controller.toggleStreamingForDevice(d.id, v ?? false);
                  },
                  title: Text(d.name),
                  subtitle: Text(
                    '${d.host}:${d.ddpPort} · ${d.capabilities.pixelCount} px',
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
          ],
        );
      },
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
