import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/engine/engine_protocol.dart';
import '../../core/engine/gradients.dart';
import '../../core/haptics/lumis_haptics.dart';
import '../../core/models/color.dart';
import '../../core/models/device.dart';
import '../../core/models/scene.dart';
import '../lights/device_dialogs.dart';
import '../lights/lights_controller.dart';
import 'custom_gradient_dialog.dart';
import 'monitor_sync_card.dart';
import 'monitor_sync_controller.dart';

const _effectColors = <RgbColor>[
  RgbColor(72, 180, 255),
  RgbColor(255, 118, 72),
  RgbColor(96, 232, 168),
  RgbColor(196, 128, 255),
  RgbColor(255, 206, 108),
];

class EffectsScreen extends StatelessWidget {
  const EffectsScreen({
    super.key,
    required this.controller,
    this.monitorSync,
  });

  final RoomController controller;
  final MonitorSyncController? monitorSync;

  String _roomNameFor(String roomId) {
    for (final r in controller.rooms) {
      if (r.id == roomId) return r.name;
    }
    return 'Unassigned';
  }

  @override
  Widget build(BuildContext context) {
    final hasVideoTab = monitorSync != null;
    final selectedTab = hasVideoTab ? controller.effectsTabIndex : 0;
    final videoClaimedIds = controller.videoSyncDeviceIds;

    final allDdpDevices = controller.devices
        .where((d) => d.capabilities.supportsDdp)
        .toList(growable: false);
    final activeTargets = allDdpDevices
        .where((d) => d.streamingEnabled && !videoClaimedIds.contains(d.id))
        .toList(growable: false);

    return ValueListenableBuilder<EngineTelemetry>(
      valueListenable: controller.engine.telemetry,
      builder: (context, telemetry, _) {
        final sendingLive = telemetry.running && activeTargets.isNotEmpty;
        final activeMode = controller.activeEffect;

        return ListView(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 24),
          children: [
            if (hasVideoTab) ...[
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment<int>(
                      value: 0,
                      icon: Icon(Icons.graphic_eq, size: 17),
                      label: Text('Audio'),
                    ),
                    ButtonSegment<int>(
                      value: 1,
                      icon: Icon(Icons.desktop_windows_outlined, size: 17),
                      label: Text('Video'),
                    ),
                  ],
                  selected: {selectedTab},
                  onSelectionChanged: (selection) {
                    if (selection.isEmpty) return;
                    LumisHaptics.tick();
                    controller.setEffectsTabIndex(selection.first);
                  },
                ),
              ),
              const SizedBox(height: 12),
            ],

            if (selectedTab == 1 && monitorSync != null) ...[
              MonitorSyncCard(
                monitorSync: monitorSync!,
                roomController: controller,
              ),
            ] else ...[
            // 1. Live preview + target status
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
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
                                activeMode.isAudioReactive
                                    ? 'Audio-Reactive Stream'
                                    : 'LED Stream',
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
                                    ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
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
                          : 'Ready for ${activeTargets.length} '
                                'device${activeTargets.length == 1 ? '' : 's'} — press Start',
                    ),
                    const SizedBox(height: 14),
                    _StripPreviewBar(rgb: telemetry.previewRgb),
                    if (activeMode.isAudioReactive) ...[
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          _MiniMeter(label: 'Energy', value: telemetry.energy),
                          const SizedBox(width: 12),
                          _MiniMeter(label: 'Beat', value: telemetry.beat),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            // 2. Effect mode + multi-stop gradients + tuning knobs
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ValueListenableBuilder<bool>(
                      valueListenable: controller.engine.hasMic,
                      builder: (context, hasMic, _) => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                'MUSIC-REACTIVE',
                                style: Theme.of(context)
                                    .textTheme
                                    .labelSmall
                                    ?.copyWith(
                                      color: hasMic
                                          ? Theme.of(context)
                                              .colorScheme
                                              .primary
                                          : Theme.of(context)
                                              .colorScheme
                                              .onSurfaceVariant,
                                      letterSpacing: 1.2,
                                    ),
                              ),
                              if (!hasMic) ...[
                                const SizedBox(width: 8),
                                const Text(
                                  '· No microphone detected',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: LumisTheme.warnAmber,
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 8),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                for (final mode in EffectMode.values.where(
                                  (m) => m.isAudioReactive,
                                )) ...[
                                  ChoiceChip(
                                    visualDensity: VisualDensity.compact,
                                    avatar: Icon(
                                      Icons.graphic_eq,
                                      size: 15,
                                      color: activeMode == mode && hasMic
                                          ? Theme.of(context)
                                              .colorScheme
                                              .primary
                                          : Theme.of(context)
                                              .colorScheme
                                              .onSurfaceVariant,
                                    ),
                                    label: Text(mode.label),
                                    selected: activeMode == mode,
                                    onSelected: hasMic
                                        ? (_) {
                                            LumisHaptics.tick();
                                            controller.setEffectMode(mode);
                                          }
                                        : null,
                                    showCheckmark: false,
                                    side: BorderSide(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .outlineVariant,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'PLAIN / AMBIENT',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        letterSpacing: 1.2,
                      ),
                    ),
                    const SizedBox(height: 8),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final mode in EffectMode.values.where(
                            (m) => !m.isAudioReactive,
                          )) ...[
                            ChoiceChip(
                              visualDensity: VisualDensity.compact,
                              avatar: Icon(
                                switch (mode) {
                                  EffectMode.fade => Icons.gradient,
                                  EffectMode.solid => Icons.circle,
                                  _ => Icons.power_settings_new,
                                },
                                size: 14,
                                color: activeMode == mode
                                    ? Theme.of(context).colorScheme.onSurface
                                    : Theme.of(context).colorScheme.onSurfaceVariant,
                              ),
                              label: Text(mode.label),
                              selected: activeMode == mode,
                              onSelected: (_) {
                                LumisHaptics.tick();
                                controller.setEffectMode(mode);
                              },
                              showCheckmark: false,
                              side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
                            ),
                            const SizedBox(width: 6),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: (activeMode.isAudioReactive
                                    ? Theme.of(context).colorScheme.primary
                                    : Theme.of(context).colorScheme.onSurfaceVariant)
                                .withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            activeMode.isAudioReactive ? 'Audio' : 'Plain',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: activeMode.isAudioReactive
                                  ? Theme.of(context).colorScheme.primary
                                  : Theme.of(context).colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            activeMode.description,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.onSurfaceVariant,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // Gradient picker (for gradient-driven effects)
                    if (activeMode == EffectMode.scroll ||
                        activeMode == EffectMode.energy ||
                        activeMode == EffectMode.wavelength ||
                        activeMode == EffectMode.beatPulse ||
                        activeMode == EffectMode.fade) ...[
                      Row(
                        children: [
                          Text(
                            'GRADIENT',
                            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              color: Theme.of(context).colorScheme.onSurfaceVariant,
                              letterSpacing: 1.2,
                            ),
                          ),
                          const Spacer(),
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                            ),
                            onPressed: () async {
                              LumisHaptics.tick();
                              final result = await showCustomGradientDialog(
                                context,
                                currentGradientId: controller.gradientId,
                              );
                              if (result != null && !result.deleted) {
                                controller.saveCustomGradient(
                                  name: result.name,
                                  stops: result.stops,
                                );
                              }
                            },
                            icon: const Icon(Icons.add, size: 15),
                            label: const Text(
                              'Custom',
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      SizedBox(
                        height: 54,
                        child: Builder(
                          builder: (_) {
                            final allGradients = [
                              ...controller.customGradients,
                              ...LumisGradients.all,
                            ];
                            final customCount =
                                controller.customGradients.length;
                            return ListView.separated(
                              scrollDirection: Axis.horizontal,
                              itemCount: allGradients.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(width: 8),
                              itemBuilder: (_, i) {
                                final g = allGradients[i];
                                final isCustom = i < customCount;
                                final selected = controller.gradientId == g.id;
                                Future<void> openEditor() async {
                                  final result = await showCustomGradientDialog(
                                    context,
                                    currentGradientId: g.id,
                                    initialName: g.name,
                                    initialStops: g.stops,
                                    isEditing: true,
                                  );
                                  if (result == null) return;
                                  if (result.deleted) {
                                    controller.deleteCustomGradient(g.id);
                                  } else {
                                    controller.saveCustomGradient(
                                      name: result.name,
                                      stops: result.stops,
                                      existingId: g.id,
                                    );
                                  }
                                }
                                return InkWell(
                                  borderRadius: BorderRadius.circular(10),
                                  onLongPress: isCustom ? openEditor : null,
                                  onTap: () async {
                                    LumisHaptics.tick();
                                    if (isCustom && selected) {
                                      await openEditor();
                                    } else {
                                      controller.setGradientId(g.id);
                                    }
                                  },
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 140),
                                    width: 88,
                                    padding: const EdgeInsets.all(4),
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(10),
                                      color: Theme.of(context)
                                          .colorScheme
                                          .surfaceContainerHigh,
                                      border: Border.all(
                                        color: selected
                                            ? Colors.white
                                            : Theme.of(context)
                                                .colorScheme
                                                .outlineVariant,
                                        width: selected ? 2 : 1,
                                      ),
                                    ),
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Expanded(
                                          child: DecoratedBox(
                                            decoration: BoxDecoration(
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                              gradient: LinearGradient(
                                                colors: [
                                                  for (final s in g.stops)
                                                    Color.fromARGB(
                                                      255,
                                                      s.r,
                                                      s.g,
                                                      s.b,
                                                    ),
                                                ],
                                              ),
                                            ),
                                            child: const SizedBox.expand(),
                                          ),
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          isCustom && selected
                                              ? '✎ ${g.name}'
                                              : g.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontSize: 10),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],

                    // Solid color swatches (for Single Color)
                    if (activeMode == EffectMode.solid) ...[
                      Row(
                        children: [
                          Text(
                            'Color',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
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
                    ],

                    // Effect tuning sliders
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Mirror symmetry'),
                      subtitle: const Text(
                        'Center-out symmetrical effect across the strip',
                      ),
                      value: controller.mirror,
                      onChanged: (v) {
                        LumisHaptics.toggle();
                        controller.setMirror(v);
                      },
                    ),
                    _LabeledSlider(
                      label: 'Blur',
                      valueText: controller.blur.toStringAsFixed(1),
                      value: controller.blur,
                      min: 0.0,
                      max: 3.0,
                      onChanged: controller.setBlur,
                    ),
                    _LabeledSlider(
                      label: 'Trail',
                      valueText: '${(controller.decay * 100).round()}%',
                      value: controller.decay,
                      min: 0.1,
                      max: 0.96,
                      onChanged: controller.setDecay,
                    ),
                    _LabeledSlider(
                      label: 'Speed',
                      valueText: '${controller.speed.toStringAsFixed(1)}×',
                      value: controller.speed,
                      min: 0.2,
                      max: 3.0,
                      onChanged: controller.setSpeed,
                    ),
                    _LabeledSlider(
                      label: 'Target FPS',
                      valueText: '${controller.targetFps} FPS',
                      value: controller.targetFps.toDouble(),
                      min: 15,
                      max: 40,
                      divisions: 5,
                      onChanged: (v) {
                        final fps = v.round();
                        LumisHaptics.fpsDetent(fps);
                        controller.setTargetFps(fps);
                      },
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: () {
                          LumisHaptics.confirm();
                          controller.resetEffectDefaults();
                        },
                        icon: const Icon(Icons.restart_alt_rounded, size: 18),
                        label: const Text('Reset defaults'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            // 3. Audio gain controls (only shown for music-reactive effects)
            if (activeMode.isAudioReactive)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            'MIC GAIN & SENSITIVITY',
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(
                                  color: Theme.of(context).colorScheme.onSurfaceVariant,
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
                              color: Theme.of(context).colorScheme.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
                            ),
                            child: Text(
                              'Gain ${telemetry.appliedGain.toStringAsFixed(2)}×',
                              style: Theme.of(context).textTheme.labelSmall
                                  ?.copyWith(
                                    color: Theme.of(context).colorScheme.primary,
                                    fontWeight: FontWeight.w600,
                                  ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Icon(
                            Icons.mic,
                            size: 16,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              telemetry.running
                                  ? 'Listening to microphone automatically'
                                  : 'Mic activates automatically when you press Start',
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.onSurfaceVariant,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ),
                      ValueListenableBuilder<String?>(
                        valueListenable: controller.engine.micStatusMessage,
                        builder: (_, message, _) {
                          if (message == null) return const SizedBox.shrink();
                          return Padding(
                            padding: const EdgeInsets.only(top: 8),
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
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: SegmentedButton<GainMode>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment(
                              value: GainMode.auto,
                              icon: Icon(Icons.auto_fix_high, size: 15),
                              label: Text(
                                'Auto Boost (AGC)',
                                maxLines: 1,
                                softWrap: false,
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                            ButtonSegment(
                              value: GainMode.manual,
                              icon: Icon(Icons.tune, size: 15),
                              label: Text(
                                'Manual',
                                maxLines: 1,
                                softWrap: false,
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                          ],
                          selected: {controller.gainMode},
                          onSelectionChanged: (sel) {
                            LumisHaptics.tick();
                            controller.setGainMode(sel.first);
                          },
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        controller.gainMode == GainMode.auto
                            ? 'Recommended: automatically boosts quiet songs and keeps loud drops from clipping.'
                            : 'Fixed sensitivity multiplier applied before effects render.',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                          fontSize: 12,
                        ),
                      ),
                      if (controller.gainMode == GainMode.manual) ...[
                        const SizedBox(height: 6),
                        _LabeledSlider(
                          label: 'Boost',
                          valueText:
                              '${controller.manualGain.toStringAsFixed(1)}×',
                          value: controller.manualGain,
                          min: 0.2,
                          max: 4.0,
                          onChanged: controller.setManualGain,
                        ),
                      ],
                      _LabeledSlider(
                        label: 'Noise gate',
                        valueText: '${(controller.noiseGate * 100).round()}%',
                        value: controller.noiseGate,
                        min: 0.0,
                        max: 0.35,
                        onChanged: controller.setNoiseGate,
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 16),

            // 4. Target devices receiving this effect
            Text(
              'TARGET DEVICES (${activeTargets.length}/${allDdpDevices.length})',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                letterSpacing: 1.2,
              ),
            ),
            const SizedBox(height: 8),
            if (allDdpDevices.isEmpty)
              Card(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'No DDP-capable strips added yet. Add a WLED or ESPHome device in System to stream real-time effects.',
                    style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 13),
                  ),
                ),
              )
            else
              for (final d in allDdpDevices) ...[
                _TargetDeviceCard(
                  device: d,
                  roomName: _roomNameFor(d.roomId),
                  claimedByVideoSync: videoClaimedIds.contains(d.id),
                  onToggle: (v) {
                    LumisHaptics.toggle();
                    controller.toggleStreamingForDevice(d.id, v);
                  },
                ),
                const SizedBox(height: 8),
              ],
            ],
          ],
        );
      },
    );
  }
}

class _LabeledSlider extends StatelessWidget {
  const _LabeledSlider({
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
          width: 82,
          child: Text(
            label,
            style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 13),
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
          width: 52,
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
    this.claimedByVideoSync = false,
  });

  final LightDevice device;
  final String roomName;
  final ValueChanged<bool> onToggle;
  final bool claimedByVideoSync;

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
              if (claimedByVideoSync && device.streamingEnabled)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: LumisTheme.warnAmber.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Text(
                    'Paused · Video Sync active',
                    style: TextStyle(
                      color: LumisTheme.warnAmber,
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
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
      borderRadius: BorderRadius.circular(10),
      child: Container(
        height: 36,
        color: Theme.of(context).colorScheme.surfaceContainerLowest,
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
                ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: value.clamp(0.0, 1.0),
              minHeight: 6,
              backgroundColor: Theme.of(context).colorScheme.surfaceContainerHigh,
            ),
          ),
        ],
      ),
    );
  }
}
