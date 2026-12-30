import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../core/engine/monitor_sync_remote.dart';
import '../../core/engine/remote_pc_service.dart';

/// Persisted configuration for Lumis Desktop Remote (PIN pairing, clipboard,
/// and scoped file sharing).
class RemotePcConfig {
  const RemotePcConfig({
    this.sharedRoot = '',
    this.pairedDevices = const [],
    this.pairedHost = '',
    this.pairedHostname = '',
    this.pairedToken = '',
    this.pairedRootName = 'Shared',
  });

  // Desktop server fields
  final String sharedRoot;
  final List<PairedDevice> pairedDevices;

  // Android client fields
  final String pairedHost;
  final String pairedHostname;
  final String pairedToken;
  final String pairedRootName;

  bool get isPaired => pairedHost.isNotEmpty && pairedToken.isNotEmpty;

  RemotePcConfig copyWith({
    String? sharedRoot,
    List<PairedDevice>? pairedDevices,
    String? pairedHost,
    String? pairedHostname,
    String? pairedToken,
    String? pairedRootName,
  }) =>
      RemotePcConfig(
        sharedRoot: sharedRoot ?? this.sharedRoot,
        pairedDevices: pairedDevices ?? this.pairedDevices,
        pairedHost: pairedHost ?? this.pairedHost,
        pairedHostname: pairedHostname ?? this.pairedHostname,
        pairedToken: pairedToken ?? this.pairedToken,
        pairedRootName: pairedRootName ?? this.pairedRootName,
      );

  Map<String, dynamic> toJson() => {
        'sharedRoot': sharedRoot,
        'pairedDevices': pairedDevices.map((d) => d.toJson()).toList(),
        'pairedHost': pairedHost,
        'pairedHostname': pairedHostname,
        'pairedToken': pairedToken,
        'pairedRootName': pairedRootName,
      };

  factory RemotePcConfig.fromJson(Map<String, dynamic> json) {
    final rawDevices = json['pairedDevices'];
    final devices = rawDevices is List
        ? rawDevices
            .whereType<Map<String, dynamic>>()
            .map(PairedDevice.fromJson)
            .where((d) => d.token.isNotEmpty)
            .toList(growable: false)
        : const <PairedDevice>[];
    return RemotePcConfig(
      sharedRoot: json['sharedRoot'] as String? ?? '',
      pairedDevices: devices,
      pairedHost: json['pairedHost'] as String? ?? '',
      pairedHostname: json['pairedHostname'] as String? ?? '',
      pairedToken: json['pairedToken'] as String? ?? '',
      pairedRootName: json['pairedRootName'] as String? ?? 'Shared',
    );
  }
}

/// Manages Desktop Remote server (Linux) and paired client (Android) for
/// **Clipboard sharing** and **two-way File Explorer**.
class RemoteController extends ChangeNotifier {
  RemoteController({
    this.configFile,
    this.enablePlatformChannels = true,
  });

  static const _storageChannel = MethodChannel('uk.encrustace.lumis/storage');
  static const _inputChannel =
      MethodChannel('uk.encrustace.lumis/remote_input');

  final File? configFile;
  final bool enablePlatformChannels;

  final RemotePcClient _client = RemotePcClient();
  RemotePcServer? _server;
  StreamSubscription<String>? _mediaSseSub;
  HttpClient? _mediaSseClient;
  String? _mediaSseHost;
  Timer? _configSyncDebounce;

  Map<String, dynamic> Function()? onGetSharedConfig;
  Future<bool> Function(Map<String, dynamic> payload)? onApplySharedConfig;
  void Function(Map<String, dynamic> payload)? onRemoteDeviceStateReceived;

  RemotePcConfig _config = const RemotePcConfig();
  String? _localIp;
  String? _activePairingPin;
  bool _busy = false;
  bool _online = false;
  bool _hasMedia = false;
  bool _isPlaying = false;
  String _mediaTitle = '';
  String _mediaArtist = '';
  String _mediaArtUrl = '';
  bool _hasInputAccess = false;
  String? _statusMessage;
  String? _errorMessage;

  // Android file browser state
  String _currentPath = '';
  String _rootName = 'Shared';
  List<RemoteFileEntry> _entries = const [];
  String _lastClipboardPreview = '';

  bool get isLinuxHost => Platform.isLinux;
  RemotePcConfig get config => _config;
  String? get localIp => _localIp;
  String? get activePairingPin => _activePairingPin;
  bool get isPairing => _activePairingPin != null;
  int get port => RemotePcServer.defaultPort;
  bool get busy => _busy;
  bool get isOnline => _online;
  bool get hasMedia => _hasMedia;
  bool get isPlaying => _isPlaying;
  String get mediaTitle => _mediaTitle;
  String get mediaArtist => _mediaArtist;
  String get mediaArtUrl => _mediaArtUrl;
  bool get hasInputAccess => _hasInputAccess;
  String? get statusMessage => _statusMessage;
  String? get errorMessage => _errorMessage;

  String get currentPath => _currentPath;
  String get rootName => _rootName;
  List<RemoteFileEntry> get entries => _entries;
  String get lastClipboardPreview => _lastClipboardPreview;

  static String defaultSharedRoot() {
    final home = Platform.environment['HOME'] ?? Directory.current.path;
    final downloads = Directory('$home/Downloads');
    if (downloads.existsSync()) return downloads.path;
    return home;
  }

  Future<void> init() async {
    await _loadConfig();

    if (Platform.isLinux && enablePlatformChannels) {
      if (_config.sharedRoot.trim().isEmpty ||
          !Directory(_config.sharedRoot).existsSync()) {
        _config = _config.copyWith(sharedRoot: defaultSharedRoot());
        await _saveConfig();
      }

      _localIp = await MonitorSyncRemoteServer.localIp();
      _server = RemotePcServer(
        pinProvider: () => _activePairingPin,
        validTokensProvider: () =>
            _config.pairedDevices.map((d) => d.token).toList(growable: false),
        sharedRootProvider: () => _config.sharedRoot,
        onGetClipboard: () async {
          final data = await Clipboard.getData(Clipboard.kTextPlain);
          return data?.text ?? '';
        },
        onSetClipboard: (text) async {
          await Clipboard.setData(ClipboardData(text: text));
        },
        onDevicePaired: (device) async {
          _activePairingPin = null;
          _config = _config.copyWith(
            pairedDevices: [..._config.pairedDevices, device],
          );
          _statusMessage = 'Paired ${device.name}';
          _errorMessage = null;
          await _saveConfig();
          notifyListeners();
        },
        onDeviceUnpaired: (token) async {
          final next = _config.pairedDevices
              .where((d) => d.token != token)
              .toList(growable: false);
          if (next.length != _config.pairedDevices.length) {
            _config = _config.copyWith(pairedDevices: next);
            _statusMessage = 'Phone unpaired.';
            _errorMessage = null;
            await _saveConfig();
            notifyListeners();
          }
        },
        onInputEvent: _handleRemoteInput,
        mediaStatusProvider: () async {
          try {
            final res = await _inputChannel
                .invokeMapMethod<String, dynamic>('getMediaStatus');
            return (
              hasMedia: res?['hasMedia'] as bool? ?? false,
              isPlaying: res?['isPlaying'] as bool? ?? false,
              title: res?['title'] as String? ?? '',
              artist: res?['artist'] as String? ?? '',
              artUrl: res?['artUrl'] as String? ?? '',
            );
          } catch (_) {
            return (
              hasMedia: false,
              isPlaying: false,
              title: '',
              artist: '',
              artUrl: '',
            );
          }
        },
        hasInputAccessProvider: () async {
          try {
            return await _inputChannel.invokeMethod<bool>('hasInputAccess') ??
                false;
          } catch (_) {
            return false;
          }
        },
        onGetSharedConfig: () => onGetSharedConfig?.call() ?? const {},
        onApplySharedConfig: (payload) async =>
            await (onApplySharedConfig?.call(payload) ?? Future.value(false)),
        onApplyRemoteDeviceState: (payload) =>
            onRemoteDeviceStateReceived?.call(payload),
      );
      await _server!.start();
      if (enablePlatformChannels) {
        _inputChannel.setMethodCallHandler((call) async {
          if (call.method == 'onMediaChanged' && call.arguments is Map) {
            final map = Map<String, dynamic>.from(call.arguments as Map);
            _server?.broadcastMediaStatus({
              'hasMedia': map['hasMedia'] as bool? ?? false,
              'isPlaying': map['isPlaying'] as bool? ?? false,
              'title': map['title'] as String? ?? '',
              'artist': map['artist'] as String? ?? '',
              'artUrl': map['artUrl'] as String? ?? '',
            });
          }
        });
      }
      notifyListeners();
    } else if (_config.isPaired) {
      _rootName = _config.pairedRootName;
      if (enablePlatformChannels) {
        unawaited(checkConnection(silent: true));
      }
    }
  }

  /// Marks desktop offline immediately (e.g., when the live SSE stream closes).
  void markOffline() {
    _stopMediaSse();
    if (!_online) return;
    _online = false;
    notifyListeners();
  }

  /// Ensures the live SSE stream on `:41881/api/remote/events` is connected
  /// when paired (safe no-op if already open).
  void ensureSseConnected() => _startMediaSse();

  void _startMediaSse() {
    if (isLinuxHost || !enablePlatformChannels || !_config.isPaired) return;
    final host = _config.pairedHost;
    final token = _config.pairedToken;
    if (_mediaSseSub != null && _mediaSseHost == host) return;
    _stopMediaSse();
    _mediaSseHost = host;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    _mediaSseClient = client;
    unawaited(() async {
      try {
        final uri = Uri.http('$host:$port', '/api/remote/events');
        final req = await client.getUrl(uri);
        req.headers.set(RemotePcServer.tokenHeader, token);
        req.headers.set('Accept', 'text/event-stream');
        final res = await req.close();
        if (res.statusCode != HttpStatus.ok) {
          _stopMediaSse();
          return;
        }
        var currentEvent = '';
        _mediaSseSub = res
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen(
          (line) {
            if (line.startsWith('event:')) {
              currentEvent = line.substring(6).trim();
            } else if (line.startsWith('data:') && currentEvent == 'media') {
              try {
                final data =
                    jsonDecode(line.substring(5).trim()) as Map<String, dynamic>;
                _online = true;
                _hasMedia = data['hasMedia'] as bool? ?? false;
                _isPlaying = data['isPlaying'] as bool? ?? false;
                _mediaTitle = data['title'] as String? ?? '';
                _mediaArtist = data['artist'] as String? ?? '';
                _mediaArtUrl = data['artUrl'] as String? ?? '';
                notifyListeners();
              } catch (_) {}
            } else if (line.startsWith('data:') && currentEvent == 'config') {
              try {
                final data =
                    jsonDecode(line.substring(5).trim()) as Map<String, dynamic>;
                final apply = onApplySharedConfig;
                if (apply != null) unawaited(apply(data));
              } catch (_) {}
            } else if (line.startsWith('data:') &&
                currentEvent == 'device_state') {
              try {
                final data =
                    jsonDecode(line.substring(5).trim()) as Map<String, dynamic>;
                onRemoteDeviceStateReceived?.call(data);
              } catch (_) {}
            } else if (line.isEmpty) {
              currentEvent = '';
            }
          },
          onError: (_) => _stopMediaSse(),
          onDone: () => _stopMediaSse(),
          cancelOnError: true,
        );
      } catch (_) {
        _stopMediaSse();
      }
    }());
  }

  void _stopMediaSse() {
    _mediaSseSub?.cancel();
    _mediaSseSub = null;
    _mediaSseClient?.close(force: true);
    _mediaSseClient = null;
    _mediaSseHost = null;
  }

  /// Probes whether the paired desktop Lumis server is currently reachable.
  /// When online, refreshes the current directory listing too.
  Future<void> checkConnection({bool silent = false}) async {
    if (!_config.isPaired || isLinuxHost) return;
    if (!silent) {
      _busy = true;
      _errorMessage = null;
      notifyListeners();
    }
    final info = await _client.fetchInfo(_config.pairedHost);
    if (info == null) {
      _online = false;
      _busy = false;
      if (!silent) {
        _errorMessage = 'Desktop is offline (${_config.pairedHost}:$port).';
      }
      notifyListeners();
      return;
    }
    _online = true;
    _hasMedia = info.hasMedia;
    _isPlaying = info.isPlaying;
    _mediaTitle = info.mediaTitle;
    _mediaArtist = info.mediaArtist;
    _mediaArtUrl = info.mediaArtUrl;
    _hasInputAccess = info.hasInputAccess;
    _rootName = info.sharedRootName;
    if (info.hostname.isNotEmpty && info.hostname != _config.pairedHostname) {
      _config = _config.copyWith(pairedHostname: info.hostname);
    }
    _startMediaSse();
    await loadFiles(silent: true);
  }

  Future<void> _loadConfig() async {
    final file = configFile;
    if (file == null || !await file.exists()) return;
    try {
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        _config = RemotePcConfig.fromJson(decoded);
      }
    } catch (_) {}
  }

  Future<void> _saveConfig() async {
    final file = configFile;
    if (file == null) return;
    try {
      await file.parent.create(recursive: true);
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(
        const JsonEncoder.withIndent('  ').convert(_config.toJson()),
        flush: true,
      );
      await tmp.rename(file.path);
    } catch (_) {}
  }

  // ---------------------------------------------------------------------------
  // Linux Host Actions
  // ---------------------------------------------------------------------------

  /// Starts a temporary pairing session and exposes a fresh 6-digit PIN.
  void startPairing() {
    _activePairingPin = generatePairingPin();
    _errorMessage = null;
    _statusMessage = null;
    notifyListeners();
  }

  /// Cancels an active pairing session and clears the PIN.
  void cancelPairing() {
    if (_activePairingPin == null) return;
    _activePairingPin = null;
    notifyListeners();
  }

  /// Revokes a single paired phone without affecting other paired devices.
  Future<void> removePairedDevice(String id) async {
    final next = _config.pairedDevices
        .where((d) => d.id != id)
        .toList(growable: false);
    _config = _config.copyWith(pairedDevices: next);
    _statusMessage = 'Device removed.';
    _errorMessage = null;
    notifyListeners();
    await _saveConfig();
  }

  Future<bool> pickSharedRoot() async {
    try {
      final path = await _storageChannel.invokeMethod<String>('pickFolder');
      if (path == null || path.trim().isEmpty) return false;
      return await setSharedRoot(path);
    } catch (_) {
      _errorMessage = 'Folder picker unavailable.';
      notifyListeners();
      return false;
    }
  }

  Future<bool> setSharedRoot(String path) async {
    final trimmed = path.trim();
    if (trimmed.isEmpty || !await Directory(trimmed).exists()) {
      _errorMessage = 'Folder does not exist: $trimmed';
      notifyListeners();
      return false;
    }
    _config = _config.copyWith(sharedRoot: Directory(trimmed).absolute.path);
    _errorMessage = null;
    _statusMessage = 'Shared folder updated.';
    notifyListeners();
    await _saveConfig();
    return true;
  }

  // ---------------------------------------------------------------------------
  // Android Client Pairing
  // ---------------------------------------------------------------------------

  Future<bool> pairWithDesktop(String host, String pin) async {
    final h = RemotePcClient.normalizeHost(host);
    final p = pin.trim();
    if (h.isEmpty || p.length != 6) {
      _errorMessage = 'Enter PC IP and 6-digit PIN.';
      notifyListeners();
      return false;
    }
    _busy = true;
    _errorMessage = null;
    _statusMessage = null;
    notifyListeners();

    final res = await _client.pairDetailed(
      h,
      p,
      deviceName: Platform.isAndroid ? 'Android Phone' : Platform.localHostname,
    );
    _busy = false;
    if (res.error != null || res.token.isEmpty) {
      _errorMessage = res.error ??
          'Pairing failed. Check PC IP, PIN, and that Lumis is open on desktop.';
      notifyListeners();
      return false;
    }
    _config = _config.copyWith(
      pairedHost: h,
      pairedHostname: res.hostname,
      pairedToken: res.token,
      pairedRootName: res.sharedRootName,
    );
    _rootName = res.sharedRootName;
    _currentPath = '';
    _online = true;
    _statusMessage = 'Paired with ${res.hostname}';
    await _saveConfig();
    notifyListeners();
    await checkConnection(silent: true);
    return true;
  }

  Future<void> unpair() async {
    final oldHost = _config.pairedHost;
    final oldToken = _config.pairedToken;
    if (oldHost.isNotEmpty && oldToken.isNotEmpty) {
      unawaited(_client.unpair(oldHost, oldToken));
    }
    _config = _config.copyWith(
      pairedHost: '',
      pairedHostname: '',
      pairedToken: '',
      pairedRootName: 'Shared',
    );
    _online = false;
    _currentPath = '';
    _entries = const [];
    _lastClipboardPreview = '';
    _errorMessage = null;
    _statusMessage = null;
    notifyListeners();
    await _saveConfig();
  }

  // ---------------------------------------------------------------------------
  // Clipboard Sharing (2-way, zero polling)
  // ---------------------------------------------------------------------------

  Future<bool> sendClipboardToPc() async {
    if (!_config.isPaired) return false;
    _busy = true;
    _errorMessage = null;
    _statusMessage = null;
    notifyListeners();

    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    if (text.isEmpty) {
      _busy = false;
      _errorMessage = 'Phone clipboard is empty.';
      notifyListeners();
      return false;
    }

    final ok = await _client.setClipboard(
      _config.pairedHost,
      _config.pairedToken,
      text,
    );
    _busy = false;
    if (ok) {
      _online = true;
      _lastClipboardPreview = text;
      _statusMessage = 'Sent clipboard to ${_config.pairedHostname}.';
    } else {
      _online = false;
      _errorMessage = 'Desktop offline or unpaired.';
    }
    notifyListeners();
    return ok;
  }

  Future<bool> pullClipboardFromPc() async {
    if (!_config.isPaired) return false;
    _busy = true;
    _errorMessage = null;
    _statusMessage = null;
    notifyListeners();

    final text = await _client.getClipboard(
      _config.pairedHost,
      _config.pairedToken,
    );
    _busy = false;
    if (text == null) {
      _online = false;
      _errorMessage = 'Desktop offline or unpaired.';
      notifyListeners();
      return false;
    }
    _online = true;
    if (text.isNotEmpty) {
      await Clipboard.setData(ClipboardData(text: text));
      _lastClipboardPreview = text;
      _statusMessage = 'Copied PC clipboard to phone.';
    } else {
      _lastClipboardPreview = '';
      _statusMessage = 'PC clipboard is empty (or Lumis window is unfocused on Wayland).';
    }
    notifyListeners();
    return true;
  }

  // ---------------------------------------------------------------------------
  // File Explorer (2-way browse, download, upload, mkdir, delete)
  // ---------------------------------------------------------------------------

  Future<void> loadFiles({String? path, bool silent = false}) async {
    if (!_config.isPaired) return;
    final targetPath = path ?? _currentPath;
    if (!silent) {
      _busy = true;
      _errorMessage = null;
      notifyListeners();
    }
    final res = await _client.listFiles(
      _config.pairedHost,
      _config.pairedToken,
      path: targetPath,
    );
    _busy = false;
    if (res == null) {
      _online = false;
      if (!silent) {
        _errorMessage = 'Desktop is offline (${_config.pairedHostname}).';
      }
      notifyListeners();
      return;
    }
    _online = true;
    _rootName = res.rootName;
    _currentPath = res.path;
    _entries = res.entries;
    notifyListeners();
  }

  Future<void> navigateUp() async {
    if (_currentPath.isEmpty) return;
    final parts = _currentPath.split('/')..removeLast();
    await loadFiles(path: parts.join('/'));
  }

  Future<String?> downloadEntry(RemoteFileEntry entry) async {
    if (!_config.isPaired || entry.isDir) return null;
    _busy = true;
    _errorMessage = null;
    _statusMessage = 'Downloading ${entry.name}…';
    notifyListeners();

    String baseDir;
    try {
      final dir =
          await _storageChannel.invokeMethod<String>('getDownloadsDir');
      baseDir = (dir != null && dir.isNotEmpty)
          ? dir
          : '${Directory.systemTemp.path}/lumis_downloads';
    } catch (_) {
      baseDir = '${Directory.systemTemp.path}/lumis_downloads';
    }
    final dest = File('$baseDir/${sanitizeFileName(entry.name)}');
    final ok = await _client.downloadFile(
      _config.pairedHost,
      _config.pairedToken,
      entry.path,
      dest,
    );
    _busy = false;
    if (ok) {
      _statusMessage = 'Saved to ${dest.path}';
      notifyListeners();
      return dest.path;
    }
    _errorMessage = 'Failed to download ${entry.name}.';
    _statusMessage = null;
    notifyListeners();
    return null;
  }

  Future<bool> pickAndUploadFile() async {
    if (!_config.isPaired) return false;
    Map<dynamic, dynamic>? picked;
    try {
      picked = await _storageChannel.invokeMethod<Map<dynamic, dynamic>>(
        'pickFile',
      );
    } catch (_) {
      _errorMessage = 'File picker is only available on Android.';
      notifyListeners();
      return false;
    }
    if (picked == null) return false;
    final path = picked['path'] as String?;
    final name = picked['name'] as String?;
    if (path == null || name == null) return false;

    final file = File(path);
    _busy = true;
    _errorMessage = null;
    _statusMessage = 'Uploading $name…';
    notifyListeners();

    final ok = await _client.uploadFile(
      _config.pairedHost,
      _config.pairedToken,
      _currentPath,
      name,
      file,
    );
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
    _busy = false;
    if (ok) {
      _statusMessage = 'Uploaded $name';
      await loadFiles(silent: true);
    } else {
      _errorMessage = 'Upload failed for $name.';
      _statusMessage = null;
      notifyListeners();
    }
    return ok;
  }

  Future<bool> createFolder(String name) async {
    if (!_config.isPaired) return false;
    final safe = sanitizeFileName(name);
    final target = _currentPath.isEmpty ? safe : '$_currentPath/$safe';
    final ok = await _client.mkdir(
      _config.pairedHost,
      _config.pairedToken,
      target,
    );
    if (ok) {
      _statusMessage = 'Created folder $safe';
      await loadFiles(silent: true);
    } else {
      _errorMessage = 'Could not create folder $safe.';
      notifyListeners();
    }
    return ok;
  }

  Future<bool> deleteEntry(RemoteFileEntry entry) async {
    if (!_config.isPaired) return false;
    final ok = await _client.deleteFile(
      _config.pairedHost,
      _config.pairedToken,
      entry.path,
    );
    if (ok) {
      _statusMessage = 'Deleted ${entry.name}';
      await loadFiles(silent: true);
    } else {
      _errorMessage =
          'Could not delete ${entry.name}${entry.isDir ? ' (folder must be empty)' : ''}.';
      notifyListeners();
    }
    return ok;
  }

  // ---------------------------------------------------------------------------
  // Remote Trackpad & Virtual Keyboard (Linux Host Handler)
  // ---------------------------------------------------------------------------

  Future<void> _handleRemoteInput(Map<String, dynamic> event) async {
    final type = event['type'] as String? ?? '';
    try {
      switch (type) {
        case 'move':
          await _inputChannel.invokeMethod('move', {
            'dx': (event['dx'] as num?)?.toDouble() ?? 0.0,
            'dy': (event['dy'] as num?)?.toDouble() ?? 0.0,
          });
          break;
        case 'scroll':
          await _inputChannel.invokeMethod('scroll', {
            'dx': (event['dx'] as num?)?.toDouble() ?? 0.0,
            'dy': (event['dy'] as num?)?.toDouble() ?? 0.0,
          });
          break;
        case 'click':
          await _inputChannel.invokeMethod('click', {
            'button': event['button'] as String? ?? 'left',
          });
          break;
        case 'text':
          await _inputChannel.invokeMethod('text', {
            'text': event['text'] as String? ?? '',
          });
          break;
        case 'key':
          await _inputChannel.invokeMethod('key', {
            'key': event['key'] as String? ?? '',
          });
          break;
      }
    } catch (_) {}
  }

  // ---------------------------------------------------------------------------
  // Remote Trackpad & Virtual Keyboard (Android Client Senders)
  // ---------------------------------------------------------------------------

  Future<void> sendPointerMove(double dx, double dy) async {
    if (!_config.isPaired) return;
    await _client.sendInput(
      _config.pairedHost,
      _config.pairedToken,
      {'type': 'move', 'dx': dx, 'dy': dy},
    );
  }

  Future<void> sendPointerScroll(double dx, double dy) async {
    if (!_config.isPaired) return;
    await _client.sendInput(
      _config.pairedHost,
      _config.pairedToken,
      {'type': 'scroll', 'dx': dx, 'dy': dy},
    );
  }

  Future<void> sendPointerClick(String button) async {
    if (!_config.isPaired) return;
    await _client.sendInput(
      _config.pairedHost,
      _config.pairedToken,
      {'type': 'click', 'button': button},
    );
  }

  Future<void> sendRemoteText(String text) async {
    if (!_config.isPaired || text.isEmpty) return;
    await _client.sendInput(
      _config.pairedHost,
      _config.pairedToken,
      {'type': 'text', 'text': text},
    );
  }

  Future<void> sendRemoteKey(String key) async {
    if (!_config.isPaired || key.isEmpty) return;
    if (key == 'media_play' && _hasMedia) {
      _isPlaying = !_isPlaying;
      notifyListeners();
    }
    await _client.sendInput(
      _config.pairedHost,
      _config.pairedToken,
      {'type': 'key', 'key': key},
    );
  }

  /// Broadcasts or pushes a live power/brightness/color update to paired peers
  /// over the existing `:41881` connection (zero polling).
  void notifyLocalDeviceStateChanged(Map<String, dynamic> payload) {
    if (isLinuxHost) {
      _server?.broadcastDeviceState(payload);
    } else if (_online && _config.isPaired) {
      unawaited(
        _client.pushDeviceState(
          _config.pairedHost,
          _config.pairedToken,
          payload,
        ),
      );
    }
  }

  /// Schedules a debounced shared-config sync (desktop broadcasts over SSE;
  /// Android pushes to paired desktop when online).
  void notifyLocalConfigChanged() {
    _configSyncDebounce?.cancel();
    _configSyncDebounce = Timer(const Duration(milliseconds: 250), () async {
      final getter = onGetSharedConfig;
      if (getter == null) return;
      final payload = getter();
      if (isLinuxHost) {
        _server?.broadcastConfig(payload);
      } else if (_online && _config.isPaired) {
        await _client.pushSharedConfig(
          _config.pairedHost,
          _config.pairedToken,
          payload,
        );
      }
    });
  }

  @override
  Future<void> dispose() async {
    _configSyncDebounce?.cancel();
    _stopMediaSse();
    await _server?.stop();
    super.dispose();
  }
}
