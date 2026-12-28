import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/engine/remote_pc_service.dart';
import '../../core/haptics/lumis_haptics.dart';
import 'remote_controller.dart';

Future<bool> _confirmUnpair(
  BuildContext context, {
  required String title,
  required String message,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: LumisTheme.errRed),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Unpair'),
        ),
      ],
    ),
  );
  return ok == true;
}

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

/// Clean, uncrowded Remote tab for **pairing, two-way clipboard sharing,
/// and scoped file transfer** between Android and Linux desktop.
class RemoteScreen extends StatelessWidget {
  const RemoteScreen({
    super.key,
    required this.remote,
    this.defaultHost = '',
  });

  final RemoteController remote;
  final String defaultHost;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: remote,
      builder: (context, _) {
        if (remote.isLinuxHost) {
          return _LinuxRemoteHostView(remote: remote);
        }
        return _AndroidRemoteClientView(
          remote: remote,
          defaultHost: defaultHost,
        );
      },
    );
  }
}

class _LinuxRemoteHostView extends StatelessWidget {
  const _LinuxRemoteHostView({required this.remote});

  final RemoteController remote;

  @override
  Widget build(BuildContext context) {
    final r = remote;
    final scheme = Theme.of(context).colorScheme;

    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 24),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.phonelink_rounded, size: 18, color: scheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Paired Devices',
                            style: Theme.of(context)
                                .textTheme
                                .titleSmall
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                          if (r.localIp != null)
                            Text(
                              '${r.localIp}:${r.port}',
                              style: TextStyle(
                                fontSize: 11,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (!r.isPairing)
                      FilledButton.tonalIcon(
                        onPressed: () {
                          LumisHaptics.toggle();
                          r.startPairing();
                        },
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('Pair'),
                      )
                    else
                      TextButton(
                        onPressed: r.cancelPairing,
                        child: const Text('Cancel'),
                      ),
                  ],
                ),
                if (r.isPairing) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: scheme.primary.withValues(alpha: 0.6)),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'ENTER THIS PIN ON YOUR PHONE',
                                style: TextStyle(
                                  fontSize: 10,
                                  letterSpacing: 1.1,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                r.activePairingPin ?? '------',
                                style: Theme.of(context)
                                    .textTheme
                                    .headlineSmall
                                    ?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 6,
                                    ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Copy PIN',
                          icon: const Icon(Icons.copy_rounded, size: 18),
                          onPressed: () {
                            final pin = r.activePairingPin;
                            if (pin == null) return;
                            Clipboard.setData(ClipboardData(text: pin));
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Pairing PIN copied'),
                                duration: Duration(seconds: 2),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                if (r.config.pairedDevices.isEmpty)
                  Text(
                    r.isPairing
                        ? 'Waiting for your phone to connect…'
                        : 'No paired phones yet. Tap Pair to show a 6-digit PIN.',
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  )
                else
                  for (final dev in r.config.pairedDevices)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        Icons.smartphone_rounded,
                        size: 20,
                        color: scheme.primary,
                      ),
                      title: Text(dev.name),
                      subtitle: const Text(
                        'Paired · Clipboard & Files',
                        style: TextStyle(fontSize: 11),
                      ),
                      trailing: IconButton(
                        tooltip: 'Unpair',
                        icon: Icon(
                          Icons.link_off_rounded,
                          size: 18,
                          color: scheme.onSurfaceVariant,
                        ),
                        onPressed: () async {
                          final ok = await _confirmUnpair(
                            context,
                            title: 'Unpair ${dev.name}?',
                            message:
                                'This phone will need a new pairing PIN to reconnect.',
                          );
                          if (ok) {
                            LumisHaptics.destructive();
                            await r.removePairedDevice(dev.id);
                          }
                        },
                      ),
                    ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.folder_shared_outlined,
                        size: 18, color: scheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Shared Folder',
                        style: Theme.of(context)
                            .textTheme
                            .titleSmall
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  r.config.sharedRoot,
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonalIcon(
                    onPressed: () async {
                      LumisHaptics.tick();
                      await r.pickSharedRoot();
                    },
                    icon: const Icon(Icons.folder_open_outlined, size: 18),
                    label: const Text('Choose folder…'),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (r.errorMessage != null || r.statusMessage != null) ...[
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              r.errorMessage ?? r.statusMessage!,
              style: TextStyle(
                fontSize: 12,
                color: r.errorMessage != null
                    ? LumisTheme.warnAmber
                    : scheme.primary,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _AndroidRemoteClientView extends StatefulWidget {
  const _AndroidRemoteClientView({
    required this.remote,
    required this.defaultHost,
  });

  final RemoteController remote;
  final String defaultHost;

  @override
  State<_AndroidRemoteClientView> createState() =>
      _AndroidRemoteClientViewState();
}

class _AndroidRemoteClientViewState extends State<_AndroidRemoteClientView> {
  late final TextEditingController _hostCtrl = TextEditingController(
    text: widget.remote.config.pairedHost.isNotEmpty
        ? widget.remote.config.pairedHost
        : widget.defaultHost,
  );
  final TextEditingController _pinCtrl = TextEditingController();
  int _mode = 0; // 0 = Trackpad & Keyboard, 1 = Files
  bool _padLocked = false;

  void _toast(String msg, {bool isError = false}) {
    if (!mounted || msg.isEmpty) return;
    final scheme = Theme.of(context).colorScheme;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          backgroundColor:
              isError ? scheme.errorContainer : scheme.inverseSurface,
          content: Text(
            msg,
            style: TextStyle(
              color: isError
                  ? scheme.onErrorContainer
                  : scheme.onInverseSurface,
            ),
          ),
          duration: const Duration(seconds: 2),
        ),
      );
  }

  @override
  void dispose() {
    _hostCtrl.dispose();
    _pinCtrl.dispose();
    super.dispose();
  }

  Future<void> _showNewFolderDialog() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New folder'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Folder name'),
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (name != null && name.isNotEmpty) {
      await widget.remote.createFolder(name);
    }
  }

  Future<void> _confirmDelete(RemoteFileEntry entry) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete ${entry.name}?'),
        content: Text(
          entry.isDir
              ? 'Only empty folders can be deleted.'
              : 'This removes the file from your desktop shared folder.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: LumisTheme.errRed),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok == true) {
      LumisHaptics.destructive();
      await widget.remote.deleteEntry(entry);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.remote;
    final scheme = Theme.of(context).colorScheme;

    if (!r.config.isPaired) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 24),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.desktop_windows_outlined,
                          size: 18, color: scheme.primary),
                      const SizedBox(width: 8),
                      Text(
                        'Pair with Linux Desktop',
                        style: Theme.of(context)
                            .textTheme
                            .titleSmall
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Open Lumis → Remote on your desktop to view the 6-digit pairing PIN.',
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _hostCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Linux PC IP',
                      hintText: '192.168.1.20',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _pinCtrl,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    decoration: const InputDecoration(
                      labelText: '6-digit PIN',
                      isDense: true,
                      counterText: '',
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: r.busy
                          ? null
                          : () async {
                              LumisHaptics.confirm();
                              await r.pairWithDesktop(
                                _hostCtrl.text,
                                _pinCtrl.text,
                              );
                            },
                      icon: const Icon(Icons.link_rounded, size: 18),
                      label: Text(r.busy ? 'Pairing…' : 'Pair'),
                    ),
                  ),
                  if (r.errorMessage != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      r.errorMessage!,
                      style: const TextStyle(
                        color: LumisTheme.warnAmber,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      );
    }

    final breadcrumb = r.currentPath.isEmpty
        ? r.rootName
        : '${r.rootName} / ${r.currentPath.replaceAll('/', ' / ')}';

    return RefreshIndicator(
      onRefresh: () => r.checkConnection(),
      child: ListView(
        physics: _padLocked
            ? const NeverScrollableScrollPhysics()
            : const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 24),
        children: [
          // Header status row
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: r.isOnline ? LumisTheme.okGreen : LumisTheme.warnAmber,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${r.config.pairedHostname} · ${r.isOnline ? 'Online' : 'Offline'}',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: r.isOnline
                              ? scheme.onSurface
                              : LumisTheme.warnAmber,
                          fontWeight: FontWeight.w500,
                        ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  tooltip: 'Refresh status',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  onPressed: r.busy ? null : () => r.checkConnection(),
                ),
                TextButton(
                  onPressed: () async {
                    final ok = await _confirmUnpair(
                      context,
                      title: 'Unpair ${r.config.pairedHostname}?',
                      message:
                          'You will need a new 6-digit PIN from your desktop to reconnect.',
                    );
                    if (ok) {
                      LumisHaptics.destructive();
                      await r.unpair();
                    }
                  },
                  child: const Text('Unpair'),
                ),
              ],
            ),
          ),

          if (!r.isOnline) ...[
            const SizedBox(height: 6),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.cloud_off_rounded,
                          size: 20,
                          color: LumisTheme.warnAmber,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Desktop is offline',
                          style: Theme.of(context)
                              .textTheme
                              .titleSmall
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Could not reach ${r.config.pairedHost}:${r.port}. Start Lumis on your PC (or check Wi-Fi) to use Clipboard, Media, Trackpad & Files.',
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.tonalIcon(
                      onPressed: r.busy ? null : () => r.checkConnection(),
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: Text(r.busy ? 'Checking…' : 'Retry'),
                    ),
                  ],
                ),
              ),
            ),
          ] else ...[
          // Clipboard Sharing Card
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'CLIPBOARD',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          letterSpacing: 1.1,
                        ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed: r.busy
                              ? null
                              : () async {
                                  LumisHaptics.tick();
                                  final ok = await r.sendClipboardToPc();
                                  _toast(
                                    ok
                                        ? 'Sent to PC clipboard'
                                        : (r.errorMessage ?? 'Could not send'),
                                    isError: !ok,
                                  );
                                },
                          icon: const Icon(Icons.upload_rounded, size: 18),
                          label: const Text('Send to PC'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed: r.busy
                              ? null
                              : () async {
                                  LumisHaptics.tick();
                                  final ok = await r.pullClipboardFromPc();
                                  // Android 12+ already shows its own native toast
                                  // when Clipboard.setData copies non-empty text.
                                  if (!ok || r.lastClipboardPreview.isEmpty) {
                                    _toast(
                                      r.errorMessage ??
                                          r.statusMessage ??
                                          'PC clipboard is empty',
                                      isError: !ok,
                                    );
                                  }
                                },
                          icon: const Icon(Icons.download_rounded, size: 18),
                          label: const Text('Get from PC'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),

          // Compact Media & Volume Controls (works independently of Video Sync)
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    child: IconButton.filledTonal(
                      tooltip: r.hasMedia ? 'Previous track' : 'No media session',
                      icon: const Icon(Icons.skip_previous_rounded, size: 20),
                      onPressed: r.hasMedia
                          ? () {
                              LumisHaptics.tick();
                              r.sendRemoteKey('media_prev');
                            }
                          : null,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: IconButton.filled(
                      tooltip: r.hasMedia
                          ? (r.isPlaying ? 'Pause' : 'Play')
                          : 'No media session',
                      icon: Icon(
                        r.isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        size: 22,
                      ),
                      onPressed: r.hasMedia
                          ? () {
                              LumisHaptics.tick();
                              r.sendRemoteKey('media_play');
                            }
                          : null,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: IconButton.filledTonal(
                      tooltip: r.hasMedia ? 'Next track' : 'No media session',
                      icon: const Icon(Icons.skip_next_rounded, size: 20),
                      onPressed: r.hasMedia
                          ? () {
                              LumisHaptics.tick();
                              r.sendRemoteKey('media_next');
                            }
                          : null,
                    ),
                  ),
                  Container(
                    width: 1,
                    height: 24,
                    margin: const EdgeInsets.symmetric(horizontal: 8),
                    color: scheme.outlineVariant,
                  ),
                  Expanded(
                    child: IconButton.filledTonal(
                      tooltip: 'Mute / Unmute',
                      icon: const Icon(Icons.volume_off_rounded, size: 19),
                      onPressed: () {
                        LumisHaptics.tick();
                        r.sendRemoteKey('vol_mute');
                      },
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: IconButton.filledTonal(
                      tooltip: 'Volume down',
                      icon: const Icon(Icons.volume_down_rounded, size: 20),
                      onPressed: () {
                        LumisHaptics.tick();
                        r.sendRemoteKey('vol_down');
                      },
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: IconButton.filledTonal(
                      tooltip: 'Volume up',
                      icon: const Icon(Icons.volume_up_rounded, size: 20),
                      onPressed: () {
                        LumisHaptics.tick();
                        r.sendRemoteKey('vol_up');
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),

          // Mode switch: Trackpad | Files
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<int>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment<int>(
                  value: 0,
                  icon: Icon(Icons.touch_app_outlined, size: 17),
                  label: Text('Trackpad'),
                ),
                ButtonSegment<int>(
                  value: 1,
                  icon: Icon(Icons.folder_outlined, size: 17),
                  label: Text('Files'),
                ),
              ],
              selected: {_mode},
              onSelectionChanged: (sel) {
                if (sel.isEmpty) return;
                LumisHaptics.tick();
                setState(() => _mode = sel.first);
              },
            ),
          ),
          const SizedBox(height: 10),

          if (_mode == 0)
            _TrackpadPanel(
              remote: r,
              onTouchActiveChanged: (active) {
                if (_padLocked != active) {
                  setState(() => _padLocked = active);
                }
              },
            )
          else
          // File Explorer Card
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (r.currentPath.isNotEmpty)
                        IconButton(
                          tooltip: 'Up',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.arrow_upward_rounded, size: 18),
                          onPressed: r.busy ? null : r.navigateUp,
                        ),
                      Expanded(
                        child: Text(
                          breadcrumb,
                          style: Theme.of(context)
                              .textTheme
                              .titleSmall
                              ?.copyWith(fontWeight: FontWeight.w600),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        tooltip: 'New folder',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.create_new_folder_outlined,
                            size: 18),
                        onPressed: r.busy ? null : _showNewFolderDialog,
                      ),
                      IconButton(
                        tooltip: 'Refresh',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        onPressed: r.busy ? null : () => r.loadFiles(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: r.busy
                          ? null
                          : () {
                              LumisHaptics.tick();
                              r.pickAndUploadFile();
                            },
                      icon: const Icon(Icons.upload_file_rounded, size: 18),
                      label: const Text('Upload file from phone'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (r.entries.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Center(
                        child: Text(
                          'Empty folder',
                          style: TextStyle(
                            fontSize: 12,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    )
                  else
                    for (final entry in r.entries)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          entry.isDir
                              ? Icons.folder_outlined
                              : Icons.insert_drive_file_outlined,
                          color: entry.isDir
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                        ),
                        title: Text(
                          entry.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: entry.isDir
                            ? null
                            : Text(
                                _formatBytes(entry.size),
                                style: const TextStyle(fontSize: 11),
                              ),
                        onTap: r.busy
                            ? null
                            : () async {
                                LumisHaptics.tick();
                                if (entry.isDir) {
                                  await r.loadFiles(path: entry.path);
                                } else {
                                  await r.downloadEntry(entry);
                                }
                              },
                        trailing: IconButton(
                          tooltip: 'Delete',
                          visualDensity: VisualDensity.compact,
                          icon: Icon(
                            Icons.delete_outline,
                            size: 18,
                            color: scheme.onSurfaceVariant,
                          ),
                          onPressed: r.busy ? null : () => _confirmDelete(entry),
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

class _TrackpadPanel extends StatefulWidget {
  const _TrackpadPanel({
    required this.remote,
    required this.onTouchActiveChanged,
  });

  final RemoteController remote;
  final ValueChanged<bool> onTouchActiveChanged;

  @override
  State<_TrackpadPanel> createState() => _TrackpadPanelState();
}

class _TrackpadPanelState extends State<_TrackpadPanel> {
  static const String _sentinel = ' ';

  final TextEditingController _hiddenKeyCtrl =
      TextEditingController(text: _sentinel);
  final FocusNode _hiddenFocus = FocusNode();
  bool _showKeyboard = false;
  bool _resettingField = false;
  double _pendingDx = 0;
  double _pendingDy = 0;
  double _pendingScrollY = 0;
  double _scrollHapticAccum = 0;
  Timer? _flushTimer;

  @override
  void dispose() {
    _flushTimer?.cancel();
    _hiddenKeyCtrl.dispose();
    _hiddenFocus.dispose();
    super.dispose();
  }

  void _resetHiddenField() {
    _resettingField = true;
    _hiddenKeyCtrl.value = const TextEditingValue(
      text: _sentinel,
      selection: TextSelection.collapsed(offset: 1),
    );
    _resettingField = false;
  }

  void _onLiveKeyChanged(String value) {
    if (_resettingField) return;
    if (value.isEmpty) {
      unawaited(widget.remote.sendRemoteKey('backspace'));
    } else if (value.startsWith(_sentinel)) {
      final typed = value.substring(_sentinel.length);
      if (typed.isNotEmpty) {
        unawaited(widget.remote.sendRemoteText(typed));
      }
    } else {
      // Handle predictive/autocorrect replacements cleanly.
      unawaited(widget.remote.sendRemoteText(value));
    }
    _resetHiddenField();
  }

  void _toggleKeyboard() {
    LumisHaptics.tick();
    setState(() => _showKeyboard = !_showKeyboard);
    if (_showKeyboard) {
      _resetHiddenField();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _hiddenFocus.requestFocus();
      });
    } else {
      _hiddenFocus.unfocus();
    }
  }

  void _scheduleFlush() {
    _flushTimer ??= Timer(const Duration(milliseconds: 22), () {
      _flushTimer = null;
      final dx = _pendingDx;
      final dy = _pendingDy;
      final sy = _pendingScrollY;
      _pendingDx = 0;
      _pendingDy = 0;
      _pendingScrollY = 0;
      if (dx.abs() > 0.2 || dy.abs() > 0.2) {
        unawaited(widget.remote.sendPointerMove(dx, dy));
      }
      if (sy.abs() > 0.2) {
        unawaited(widget.remote.sendPointerScroll(0, sy));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final specialKeys = const <(String, String)>[
      ('⌫', 'backspace'),
      ('Enter', 'enter'),
      ('Tab', 'tab'),
      ('Esc', 'esc'),
      ('←', 'left'),
      ('↑', 'up'),
      ('↓', 'down'),
      ('→', 'right'),
    ];

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Invisible 1x1 input field so the phone's native keyboard types
            // straight onto the desktop keystroke-by-keystroke (no Send box).
            SizedBox(
              width: 1,
              height: 1,
              child: Opacity(
                opacity: 0,
                child: TextField(
                  controller: _hiddenKeyCtrl,
                  focusNode: _hiddenFocus,
                  autocorrect: false,
                  enableSuggestions: false,
                  textInputAction: TextInputAction.send,
                  onChanged: _onLiveKeyChanged,
                  onSubmitted: (_) {
                    unawaited(widget.remote.sendRemoteKey('enter'));
                    _resetHiddenField();
                    _hiddenFocus.requestFocus();
                  },
                ),
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: Listener(
                    onPointerDown: (_) => widget.onTouchActiveChanged(true),
                    onPointerUp: (_) => widget.onTouchActiveChanged(false),
                    onPointerCancel: (_) => widget.onTouchActiveChanged(false),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        LumisHaptics.tick();
                        widget.remote.sendPointerClick('left');
                      },
                      onLongPress: () {
                        LumisHaptics.toggle();
                        widget.remote.sendPointerClick('right');
                      },
                      onPanUpdate: (details) {
                        _pendingDx += details.delta.dx * 1.6;
                        _pendingDy += details.delta.dy * 1.6;
                        _scheduleFlush();
                      },
                      child: Container(
                        height: 220,
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: scheme.outlineVariant),
                        ),
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.mouse_outlined,
                                size: 28,
                                color: scheme.onSurfaceVariant
                                    .withValues(alpha: 0.6),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Drag to move · Tap = Click · Hold = Right-click',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Listener(
                  onPointerDown: (_) => widget.onTouchActiveChanged(true),
                  onPointerUp: (_) => widget.onTouchActiveChanged(false),
                  onPointerCancel: (_) => widget.onTouchActiveChanged(false),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onVerticalDragUpdate: (details) {
                      _pendingScrollY += details.delta.dy * 1.2;
                      _scrollHapticAccum += details.delta.dy.abs();
                      if (_scrollHapticAccum >= 28) {
                        _scrollHapticAccum = 0;
                        LumisHaptics.tick();
                      }
                      _scheduleFlush();
                    },
                    onVerticalDragEnd: (_) => _scrollHapticAccum = 0,
                    child: Container(
                      width: 34,
                      height: 220,
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: scheme.outlineVariant),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Icon(
                              Icons.keyboard_arrow_up,
                              size: 18,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          Text(
                            'S\nC\nR\nO\nL\nL',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 9,
                              color: scheme.onSurfaceVariant,
                              height: 1.4,
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Icon(
                              Icons.keyboard_arrow_down,
                              size: 18,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonal(
                    onPressed: () {
                      LumisHaptics.tick();
                      widget.remote.sendPointerClick('left');
                    },
                    child: const Text('Left'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.tonal(
                    onPressed: () {
                      LumisHaptics.tick();
                      widget.remote.sendPointerClick('right');
                    },
                    child: const Text('Right'),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: 'Virtual keyboard',
                  icon: Icon(
                    _showKeyboard
                        ? Icons.keyboard_hide_outlined
                        : Icons.keyboard_outlined,
                  ),
                  onPressed: _toggleKeyboard,
                ),
              ],
            ),
            if (_showKeyboard) ...[
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final (label, keyName) in specialKeys) ...[
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        onPressed: () {
                          LumisHaptics.tick();
                          widget.remote.sendRemoteKey(keyName);
                        },
                        child: Text(label, style: const TextStyle(fontSize: 12)),
                      ),
                      const SizedBox(width: 6),
                    ],
                  ],
                ),
              ),
            ],
            if (!widget.remote.hasInputAccess) ...[
              const SizedBox(height: 6),
              Text(
                'First use prompts once on Linux to allow remote cursor & keyboard.',
                style: TextStyle(
                  fontSize: 11,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
