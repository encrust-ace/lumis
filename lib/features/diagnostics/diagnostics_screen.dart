import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/engine/engine_protocol.dart';
import '../rooms/room_controller.dart';
import '../rooms/rooms_screen.dart';

class DiagnosticsScreen extends StatelessWidget {
  const DiagnosticsScreen({super.key, required this.controller});

  final RoomController controller;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<EngineTelemetry>(
      valueListenable: controller.engine.telemetry,
      builder: (context, telemetry, _) {
        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          children: [
            // KPI grid
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                _StatCard(
                  label: 'ACTUAL FPS',
                  value: telemetry.actualFps.toStringAsFixed(1),
                  hint: 'Target ${telemetry.targetFps} FPS',
                ),
                _StatCard(
                  label: 'PACKET RATE',
                  value: '${telemetry.packetsPerSecond.toStringAsFixed(0)}/s',
                  hint: 'Total ${telemetry.totalPacketsSent}',
                ),
                _StatCard(
                  label: 'DROPPED',
                  value: '${telemetry.droppedFrames}',
                  hint: 'Frames skipped',
                ),
                _StatCard(
                  label: 'DSP CORE',
                  value: telemetry.nativeDspLoaded ? 'Rust FFI' : 'Dart Isolate',
                  hint: telemetry.nativeDspLoaded
                      ? 'liblumis_dsp.so'
                      : 'Pure Dart fallback',
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Fallback / HA status
            Card(
              child: ListTile(
                leading: Icon(
                  controller.haReachable ? Icons.sync : Icons.cloud_off,
                  color: controller.haReachable
                      ? LumisTheme.okGreen
                      : LumisTheme.textMuted,
                ),
                title: Text(
                  controller.haReachable
                      ? 'Home Assistant reachable (optional sync)'
                      : 'Offline / LAN-only fallback active',
                ),
                subtitle: const Text(
                  'All rooms, scenes, and DDP streaming run directly on LAN.',
                ),
              ),
            ),
            const SizedBox(height: 16),

            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'DEVICE HEALTH',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: LumisTheme.textMuted,
                        letterSpacing: 1.2,
                      ),
                ),
                TextButton.icon(
                  onPressed: controller.probeAllDevices,
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('Re-probe'),
                ),
              ],
            ),
            const SizedBox(height: 8),

            for (final d in controller.devices) ...[
              Card(
                child: ListTile(
                  title: Text(d.name),
                  subtitle: Text(
                    '${d.protocol.name.toUpperCase()} · ${d.host}:${d.effectivePort}'
                    '${d.haEntityId != null ? ' · ${d.haEntityId}' : ''}',
                  ),
                  trailing: ReachabilityBadge(
                    status: d.reachability,
                    rttMs: d.lastRttMs,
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

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.label,
    required this.value,
    required this.hint,
  });

  final String label;
  final String value;
  final String hint;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 170,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: LumisTheme.textMuted,
                      letterSpacing: 1.1,
                    ),
              ),
              const SizedBox(height: 6),
              Text(
                value,
                style: Theme.of(context)
                    .textTheme
                    .headlineSmall
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 2),
              Text(
                hint,
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: LumisTheme.textMuted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
