import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Metadata for a single file or folder exposed by [RemotePcServer].
class RemoteFileEntry {
  const RemoteFileEntry({
    required this.name,
    required this.path,
    required this.isDir,
    required this.size,
    required this.modifiedMs,
  });

  final String name;
  final String path;
  final bool isDir;
  final int size;
  final int modifiedMs;

  Map<String, dynamic> toJson() => {
        'name': name,
        'path': path,
        'isDir': isDir,
        'size': size,
        'modifiedMs': modifiedMs,
      };

  factory RemoteFileEntry.fromJson(Map<String, dynamic> json) =>
      RemoteFileEntry(
        name: json['name'] as String? ?? '',
        path: json['path'] as String? ?? '',
        isDir: json['isDir'] as bool? ?? false,
        size: (json['size'] as num?)?.toInt() ?? 0,
        modifiedMs: (json['modifiedMs'] as num?)?.toInt() ?? 0,
      );
}

/// A paired client device authorized to access clipboard and shared files.
class PairedDevice {
  const PairedDevice({
    required this.id,
    required this.name,
    required this.token,
    required this.pairedAtMs,
  });

  final String id;
  final String name;
  final String token;
  final int pairedAtMs;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'token': token,
        'pairedAtMs': pairedAtMs,
      };

  factory PairedDevice.fromJson(Map<String, dynamic> json) => PairedDevice(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? 'Phone',
        token: json['token'] as String? ?? '',
        pairedAtMs: (json['pairedAtMs'] as num?)?.toInt() ?? 0,
      );
}

class RemotePcInfo {
  const RemotePcInfo({
    required this.hostname,
    required this.sharedRootName,
    this.hasMedia = true,
    this.isPlaying = false,
    this.mediaTitle = '',
    this.mediaArtist = '',
    this.mediaArtUrl = '',
    this.hasInputAccess = false,
  });

  final String hostname;
  final String sharedRootName;
  final bool hasMedia;
  final bool isPlaying;
  final String mediaTitle;
  final String mediaArtist;
  final String mediaArtUrl;
  final bool hasInputAccess;

  Map<String, dynamic> toJson() => {
        'hostname': hostname,
        'sharedRootName': sharedRootName,
        'hasMedia': hasMedia,
        'isPlaying': isPlaying,
        'mediaTitle': mediaTitle,
        'mediaArtist': mediaArtist,
        'mediaArtUrl': mediaArtUrl,
        'hasInputAccess': hasInputAccess,
      };

  factory RemotePcInfo.fromJson(Map<String, dynamic> json) => RemotePcInfo(
        hostname: json['hostname'] as String? ?? 'desktop',
        sharedRootName: json['sharedRootName'] as String? ?? 'Shared',
        hasMedia: json['hasMedia'] as bool? ?? true,
        isPlaying: json['isPlaying'] as bool? ?? false,
        mediaTitle: json['mediaTitle'] as String? ?? '',
        mediaArtist: json['mediaArtist'] as String? ?? '',
        mediaArtUrl: json['mediaArtUrl'] as String? ?? '',
        hasInputAccess: json['hasInputAccess'] as bool? ?? false,
      );
}

/// Generates a 6-digit pairing PIN using a CSPRNG.
String generatePairingPin() {
  final rng = Random.secure();
  final n = rng.nextInt(900000) + 100000;
  return n.toString();
}

/// Generates a 32-byte random hex bearer token for paired clients.
String generateAuthToken() {
  final rng = Random.secure();
  final bytes = List<int>.generate(32, (_) => rng.nextInt(256));
  return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

bool _constTimeEq(String a, String b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}

/// Sanitizes a single filename so it cannot contain path separators or dots.
String sanitizeFileName(String raw) {
  final trimmed = raw.trim().replaceAll(RegExp(r'[/\\]'), '_');
  if (trimmed.isEmpty || trimmed == '.' || trimmed == '..') return 'file';
  return trimmed;
}

/// Resolves a relative path safely inside [rootDir].
/// Returns `null` if the resolved path escapes [rootDir] (traversal blocked).
String? resolveSafePath(String rootDir, String relativePath) {
  final normalizedRoot = Directory(rootDir).absolute.path.replaceAll('\\', '/');
  final cleanRoot = normalizedRoot.endsWith('/') && normalizedRoot.length > 1
      ? normalizedRoot.substring(0, normalizedRoot.length - 1)
      : normalizedRoot;

  final parts = <String>[];
  for (final segment in relativePath.replaceAll('\\', '/').split('/')) {
    if (segment.isEmpty || segment == '.') continue;
    if (segment == '..') {
      if (parts.isEmpty) return null;
      parts.removeLast();
    } else {
      parts.add(segment);
    }
  }
  final candidate =
      parts.isEmpty ? cleanRoot : '$cleanRoot/${parts.join('/')}';
  if (candidate != cleanRoot && !candidate.startsWith('$cleanRoot/')) {
    return null;
  }
  return candidate;
}

String _relativeToRoot(String rootDir, String fullPath) {
  final r = Directory(rootDir).absolute.path.replaceAll('\\', '/');
  final cleanRoot = r.endsWith('/') && r.length > 1 ? r.substring(0, r.length - 1) : r;
  final f = fullPath.replaceAll('\\', '/');
  if (f == cleanRoot) return '';
  if (f.startsWith('$cleanRoot/')) return f.substring(cleanRoot.length + 1);
  return '';
}

String _folderDisplayName(String rootDir) {
  final clean = rootDir.replaceAll('\\', '/');
  final trimmed = clean.endsWith('/') && clean.length > 1
      ? clean.substring(0, clean.length - 1)
      : clean;
  final idx = trimmed.lastIndexOf('/');
  return idx >= 0 && idx + 1 < trimmed.length
      ? trimmed.substring(idx + 1)
      : trimmed;
}

/// Secure LAN HTTP server hosted by Lumis on Linux desktop (port `41881`).
///
/// All `/api/remote/*` endpoints except `/info` and `/pair` require a matching
/// `X-Lumis-Token` header issued after 6-digit PIN pairing.
class RemotePcServer {
  RemotePcServer({
    required this.pinProvider,
    required this.validTokensProvider,
    required this.sharedRootProvider,
    required this.onGetClipboard,
    required this.onSetClipboard,
    this.onDevicePaired,
    this.onDeviceUnpaired,
    this.onInputEvent,
    this.hasMediaProvider,
    this.mediaStatusProvider,
    this.hasInputAccessProvider,
    this.onGetSharedConfig,
    this.onApplySharedConfig,
    this.onApplyRemoteDeviceState,
    this.port = defaultPort,
  });

  static const int defaultPort = 41881;
  static const String tokenHeader = 'x-lumis-token';

  final String? Function() pinProvider;
  final List<String> Function() validTokensProvider;
  final String Function() sharedRootProvider;
  final Future<String> Function() onGetClipboard;
  final Future<void> Function(String text) onSetClipboard;
  final Future<void> Function(PairedDevice device)? onDevicePaired;
  final Future<void> Function(String token)? onDeviceUnpaired;
  final Future<void> Function(Map<String, dynamic> event)? onInputEvent;
  final Future<bool> Function()? hasMediaProvider;
  final Future<
      ({
        bool hasMedia,
        bool isPlaying,
        String title,
        String artist,
        String artUrl,
      })> Function()? mediaStatusProvider;
  final Future<bool> Function()? hasInputAccessProvider;
  final Map<String, dynamic> Function()? onGetSharedConfig;
  final Future<bool> Function(Map<String, dynamic> payload)? onApplySharedConfig;
  final void Function(Map<String, dynamic> payload)? onApplyRemoteDeviceState;
  final int port;

  HttpServer? _server;
  final Set<HttpResponse> _sseClients = {};
  int _failedPairAttempts = 0;
  DateTime? _pairLockUntil;

  bool get isRunning => _server != null;

  Future<void> start() async {
    if (_server != null) return;
    try {
      _server = await HttpServer.bind(InternetAddress.anyIPv4, port);
      unawaited(_serve(_server!));
    } catch (_) {
      _server = null;
    }
  }

  /// Pushes a live device power/brightness/color update to connected SSE clients.
  void broadcastDeviceState(Map<String, dynamic> payload) {
    if (_sseClients.isEmpty) return;
    final msg = 'event: device_state\ndata: ${jsonEncode(payload)}\n\n';
    final dead = <HttpResponse>[];
    for (final client in List<HttpResponse>.from(_sseClients)) {
      try {
        client.write(msg);
        client.flush().catchError((_) {
          _sseClients.remove(client);
        });
      } catch (_) {
        dead.add(client);
      }
    }
    _sseClients.removeAll(dead);
  }

  /// Pushes a live shared-config update to all connected Android SSE clients.
  void broadcastConfig(Map<String, dynamic> payload) {
    if (_sseClients.isEmpty) return;
    final msg = 'event: config\ndata: ${jsonEncode(payload)}\n\n';
    final dead = <HttpResponse>[];
    for (final client in List<HttpResponse>.from(_sseClients)) {
      try {
        client.write(msg);
        client.flush().catchError((_) {
          _sseClients.remove(client);
        });
      } catch (_) {
        dead.add(client);
      }
    }
    _sseClients.removeAll(dead);
  }

  /// Pushes a live media status update to all connected Android SSE clients.
  void broadcastMediaStatus(Map<String, dynamic> status) {
    if (_sseClients.isEmpty) return;
    final payload = 'event: media\ndata: ${jsonEncode(status)}\n\n';
    final dead = <HttpResponse>[];
    for (final client in List<HttpResponse>.from(_sseClients)) {
      try {
        client.write(payload);
        client.flush().catchError((_) {
          _sseClients.remove(client);
        });
      } catch (_) {
        dead.add(client);
      }
    }
    _sseClients.removeAll(dead);
  }

  Future<void> stop() async {
    for (final client in List<HttpResponse>.from(_sseClients)) {
      try {
        await client.close();
      } catch (_) {}
    }
    _sseClients.clear();
    await _server?.close(force: true);
    _server = null;
  }

  bool _isAuthorized(HttpRequest req) {
    final token = req.headers.value(tokenHeader) ?? '';
    if (token.isEmpty) return false;
    for (final expected in validTokensProvider()) {
      if (expected.isNotEmpty && _constTimeEq(token, expected)) {
        return true;
      }
    }
    return false;
  }

  Future<void> _serve(HttpServer server) async {
    await for (final req in server) {
      final res = req.response;
      final path = req.uri.path;
      var keepOpen = false;
      try {
        if (req.method == 'GET' && path == '/api/remote/info') {
          var hasMedia = true;
          var isPlaying = false;
          var mediaTitle = '';
          var mediaArtist = '';
          var mediaArtUrl = '';
          if (mediaStatusProvider != null) {
            final ms = await mediaStatusProvider!();
            hasMedia = ms.hasMedia;
            isPlaying = ms.isPlaying;
            mediaTitle = ms.title;
            mediaArtist = ms.artist;
            mediaArtUrl = ms.artUrl;
          } else if (hasMediaProvider != null) {
            hasMedia = await hasMediaProvider!();
          }
          final hasInputAccess = hasInputAccessProvider != null
              ? await hasInputAccessProvider!()
              : false;
          res.headers.contentType = ContentType.json;
          res.statusCode = HttpStatus.ok;
          res.write(
            jsonEncode(
              RemotePcInfo(
                hostname: Platform.localHostname,
                sharedRootName: _folderDisplayName(sharedRootProvider()),
                hasMedia: hasMedia,
                isPlaying: isPlaying,
                mediaTitle: mediaTitle,
                mediaArtist: mediaArtist,
                mediaArtUrl: mediaArtUrl,
                hasInputAccess: hasInputAccess,
              ).toJson(),
            ),
          );
        } else if (req.method == 'POST' && path == '/api/remote/pair') {
          res.headers.contentType = ContentType.json;
          final now = DateTime.now();
          final activePin = pinProvider()?.trim() ?? '';
          if (activePin.isEmpty) {
            res.statusCode = HttpStatus.forbidden;
            res.write(
              jsonEncode({'error': 'Tap Pair device on desktop first.'}),
            );
          } else if (_pairLockUntil != null && now.isBefore(_pairLockUntil!)) {
            res.statusCode = HttpStatus.tooManyRequests;
            res.write(jsonEncode({'error': 'Too many attempts. Try later.'}));
          } else {
            final raw = await utf8.decoder.bind(req).join();
            final decoded = jsonDecode(raw);
            final pin = decoded is Map<String, dynamic>
                ? '${decoded['pin'] ?? ''}'
                : '';
            final deviceName = decoded is Map<String, dynamic>
                ? ('${decoded['deviceName'] ?? ''}'.trim().isNotEmpty
                    ? '${decoded['deviceName']}'.trim()
                    : 'Phone')
                : 'Phone';
            if (_constTimeEq(pin.trim(), activePin)) {
              _failedPairAttempts = 0;
              _pairLockUntil = null;
              final newToken = generateAuthToken();
              final device = PairedDevice(
                id: 'dev_${now.millisecondsSinceEpoch}',
                name: deviceName,
                token: newToken,
                pairedAtMs: now.millisecondsSinceEpoch,
              );
              await onDevicePaired?.call(device);
              res.statusCode = HttpStatus.ok;
              res.write(
                jsonEncode({
                  'token': newToken,
                  'hostname': Platform.localHostname,
                  'sharedRootName': _folderDisplayName(sharedRootProvider()),
                }),
              );
            } else {
              _failedPairAttempts++;
              if (_failedPairAttempts >= 5) {
                _pairLockUntil = now.add(const Duration(seconds: 30));
                _failedPairAttempts = 0;
              }
              res.statusCode = HttpStatus.unauthorized;
              res.write(jsonEncode({'error': 'Invalid pairing PIN.'}));
            }
          }
        } else if (!_isAuthorized(req)) {
          res.headers.contentType = ContentType.json;
          res.statusCode = HttpStatus.unauthorized;
          res.write(jsonEncode({'error': 'Pairing required.'}));
        } else if (req.method == 'POST' && path == '/api/remote/unpair') {
          final token = req.headers.value(tokenHeader) ?? '';
          await onDeviceUnpaired?.call(token);
          res.headers.contentType = ContentType.json;
          res.statusCode = HttpStatus.ok;
          res.write(jsonEncode({'ok': true}));
        } else if (req.method == 'GET' && path == '/api/remote/events') {
          keepOpen = true;
          unawaited(_handleSse(res));
          continue;
        } else if (req.method == 'GET' && path == '/api/remote/config') {
          res.headers.contentType = ContentType.json;
          res.statusCode = HttpStatus.ok;
          res.write(jsonEncode(onGetSharedConfig?.call() ?? const {}));
        } else if (req.method == 'POST' && path == '/api/remote/config') {
          res.headers.contentType = ContentType.json;
          final raw = await utf8.decoder.bind(req).join();
          final decoded = jsonDecode(raw);
          if (decoded is! Map<String, dynamic>) {
            res.statusCode = HttpStatus.badRequest;
            res.write(jsonEncode({'error': 'expected JSON object'}));
          } else {
            final applied =
                await (onApplySharedConfig?.call(decoded) ?? Future.value(false));
            if (applied) {
              broadcastConfig(onGetSharedConfig?.call() ?? decoded);
            }
            res.statusCode = HttpStatus.ok;
            res.write(jsonEncode({'ok': true, 'applied': applied}));
          }
        } else if (req.method == 'POST' && path == '/api/remote/device-state') {
          res.headers.contentType = ContentType.json;
          final raw = await utf8.decoder.bind(req).join();
          final decoded = jsonDecode(raw);
          if (decoded is! Map<String, dynamic>) {
            res.statusCode = HttpStatus.badRequest;
            res.write(jsonEncode({'error': 'expected JSON object'}));
          } else {
            onApplyRemoteDeviceState?.call(decoded);
            broadcastDeviceState(decoded);
            res.statusCode = HttpStatus.ok;
            res.write(jsonEncode({'ok': true}));
          }
        } else if (req.method == 'GET' && path == '/api/remote/clipboard') {
          final text = await onGetClipboard();
          res.headers.contentType = ContentType.json;
          res.statusCode = HttpStatus.ok;
          res.write(jsonEncode({'text': text}));
        } else if (req.method == 'POST' && path == '/api/remote/clipboard') {
          final raw = await utf8.decoder.bind(req).join();
          final decoded = jsonDecode(raw);
          if (decoded is! Map<String, dynamic>) {
            res.headers.contentType = ContentType.json;
            res.statusCode = HttpStatus.badRequest;
            res.write(jsonEncode({'error': 'expected JSON object'}));
          } else {
            final text = '${decoded['text'] ?? ''}';
            await onSetClipboard(text);
            res.headers.contentType = ContentType.json;
            res.statusCode = HttpStatus.ok;
            res.write(jsonEncode({'ok': true, 'length': text.length}));
          }
        } else if (req.method == 'GET' && path == '/api/remote/files') {
          await _handleListFiles(req, res);
        } else if (req.method == 'GET' && path == '/api/remote/files/download') {
          await _handleDownloadFile(req, res);
        } else if (req.method == 'POST' && path == '/api/remote/files/upload') {
          await _handleUploadFile(req, res);
        } else if (req.method == 'POST' && path == '/api/remote/files/mkdir') {
          await _handleMkdir(req, res);
        } else if (req.method == 'POST' && path == '/api/remote/files/delete') {
          await _handleDelete(req, res);
        } else if (req.method == 'POST' && path == '/api/remote/input') {
          res.headers.contentType = ContentType.json;
          if (onInputEvent == null) {
            res.statusCode = HttpStatus.notImplemented;
            res.write(jsonEncode({'error': 'Remote input not supported.'}));
          } else {
            final raw = await utf8.decoder.bind(req).join();
            final decoded = jsonDecode(raw);
            if (decoded is! Map<String, dynamic>) {
              res.statusCode = HttpStatus.badRequest;
              res.write(jsonEncode({'error': 'expected JSON object'}));
            } else {
              await onInputEvent!(decoded);
              res.statusCode = HttpStatus.ok;
              res.write(jsonEncode({'ok': true}));
            }
          }
        } else {
          res.headers.contentType = ContentType.json;
          res.statusCode = HttpStatus.notFound;
          res.write(jsonEncode({'error': 'not found'}));
        }
      } catch (e) {
        res.headers.contentType = ContentType.json;
        res.statusCode = HttpStatus.internalServerError;
        res.write(jsonEncode({'error': e.toString()}));
      } finally {
        if (!keepOpen) await res.close();
      }
    }
  }

  Future<void> _handleSse(HttpResponse res) async {
    res.statusCode = HttpStatus.ok;
    res.headers.contentType = ContentType('text', 'event-stream', charset: 'utf-8');
    res.headers.set('Cache-Control', 'no-cache');
    res.headers.set('Connection', 'keep-alive');
    res.bufferOutput = false;
    _sseClients.add(res);
    try {
      res.write(': connected\n\n');
      if (mediaStatusProvider != null) {
        final ms = await mediaStatusProvider!();
        final payload = jsonEncode({
          'hasMedia': ms.hasMedia,
          'isPlaying': ms.isPlaying,
          'title': ms.title,
          'artist': ms.artist,
          'artUrl': ms.artUrl,
        });
        res.write('event: media\ndata: $payload\n\n');
      }
      if (onGetSharedConfig != null) {
        final cfg = onGetSharedConfig!();
        if (cfg.isNotEmpty) {
          res.write('event: config\ndata: ${jsonEncode(cfg)}\n\n');
        }
      }
      await res.flush();
      await res.done;
    } catch (_) {
      // Client disconnected.
    } finally {
      _sseClients.remove(res);
    }
  }

  Future<void> _handleListFiles(HttpRequest req, HttpResponse res) async {
    res.headers.contentType = ContentType.json;
    final root = sharedRootProvider();
    final rel = req.uri.queryParameters['path'] ?? '';
    final target = resolveSafePath(root, rel);
    if (target == null) {
      res.statusCode = HttpStatus.forbidden;
      res.write(jsonEncode({'error': 'Invalid path'}));
      return;
    }
    final dir = Directory(target);
    if (!await dir.exists()) {
      res.statusCode = HttpStatus.notFound;
      res.write(jsonEncode({'error': 'Directory not found'}));
      return;
    }

    final entries = <RemoteFileEntry>[];
    await for (final entity in dir.list(followLinks: false)) {
      try {
        final stat = await entity.stat();
        final isDir = stat.type == FileSystemEntityType.directory;
        final isFile = stat.type == FileSystemEntityType.file;
        if (!isDir && !isFile) continue;
        final entityRel = _relativeToRoot(root, entity.path);
        final slash = entity.path.replaceAll('\\', '/').lastIndexOf('/');
        final name =
            slash >= 0 ? entity.path.substring(slash + 1) : entity.path;
        entries.add(
          RemoteFileEntry(
            name: name,
            path: entityRel,
            isDir: isDir,
            size: isDir ? 0 : stat.size,
            modifiedMs: stat.modified.millisecondsSinceEpoch,
          ),
        );
      } catch (_) {}
    }

    entries.sort((a, b) {
      if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });

    res.statusCode = HttpStatus.ok;
    res.write(
      jsonEncode({
        'rootName': _folderDisplayName(root),
        'path': _relativeToRoot(root, target),
        'entries': entries.map((e) => e.toJson()).toList(),
      }),
    );
  }

  Future<void> _handleDownloadFile(HttpRequest req, HttpResponse res) async {
    final root = sharedRootProvider();
    final rel = req.uri.queryParameters['path'] ?? '';
    final target = resolveSafePath(root, rel);
    if (target == null) {
      res.headers.contentType = ContentType.json;
      res.statusCode = HttpStatus.forbidden;
      res.write(jsonEncode({'error': 'Invalid path'}));
      return;
    }
    final file = File(target);
    if (!await file.exists()) {
      res.headers.contentType = ContentType.json;
      res.statusCode = HttpStatus.notFound;
      res.write(jsonEncode({'error': 'File not found'}));
      return;
    }
    final len = await file.length();
    final fileName = sanitizeFileName(
      file.path.replaceAll('\\', '/').split('/').last,
    );
    res.statusCode = HttpStatus.ok;
    res.headers.contentType = ContentType.binary;
    res.headers.contentLength = len;
    res.headers.set(
      'content-disposition',
      'attachment; filename="$fileName"',
    );
    await res.addStream(file.openRead());
  }

  Future<void> _handleUploadFile(HttpRequest req, HttpResponse res) async {
    res.headers.contentType = ContentType.json;
    final root = sharedRootProvider();
    final relDir = req.uri.queryParameters['path'] ?? '';
    final rawName = req.uri.queryParameters['name'] ?? 'upload.bin';
    final safeName = sanitizeFileName(rawName);
    final dirPath = resolveSafePath(root, relDir);
    if (dirPath == null) {
      res.statusCode = HttpStatus.forbidden;
      res.write(jsonEncode({'error': 'Invalid path'}));
      return;
    }
    final dir = Directory(dirPath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final finalPath = resolveSafePath(
      root,
      relDir.isEmpty ? safeName : '$relDir/$safeName',
    );
    if (finalPath == null) {
      res.statusCode = HttpStatus.forbidden;
      res.write(jsonEncode({'error': 'Invalid target file'}));
      return;
    }
    final partFile = File('$finalPath.lumis_part');
    final sink = partFile.openWrite();
    var totalBytes = 0;
    try {
      await for (final chunk in req) {
        totalBytes += chunk.length;
        sink.add(chunk);
      }
      await sink.flush();
      await sink.close();
      await partFile.rename(finalPath);
    } catch (e) {
      await sink.close();
      if (await partFile.exists()) await partFile.delete();
      rethrow;
    }
    res.statusCode = HttpStatus.ok;
    res.write(
      jsonEncode({
        'ok': true,
        'name': safeName,
        'path': _relativeToRoot(root, finalPath),
        'size': totalBytes,
      }),
    );
  }

  Future<void> _handleMkdir(HttpRequest req, HttpResponse res) async {
    res.headers.contentType = ContentType.json;
    final root = sharedRootProvider();
    final raw = await utf8.decoder.bind(req).join();
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      res.statusCode = HttpStatus.badRequest;
      res.write(jsonEncode({'error': 'expected JSON object'}));
      return;
    }
    final rel = '${decoded['path'] ?? ''}';
    final target = resolveSafePath(root, rel);
    if (target == null || target == Directory(root).absolute.path) {
      res.statusCode = HttpStatus.forbidden;
      res.write(jsonEncode({'error': 'Invalid folder path'}));
      return;
    }
    await Directory(target).create(recursive: true);
    res.statusCode = HttpStatus.ok;
    res.write(jsonEncode({'ok': true, 'path': _relativeToRoot(root, target)}));
  }

  Future<void> _handleDelete(HttpRequest req, HttpResponse res) async {
    res.headers.contentType = ContentType.json;
    final root = sharedRootProvider();
    final raw = await utf8.decoder.bind(req).join();
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      res.statusCode = HttpStatus.badRequest;
      res.write(jsonEncode({'error': 'expected JSON object'}));
      return;
    }
    final rel = '${decoded['path'] ?? ''}';
    final target = resolveSafePath(root, rel);
    final cleanRoot = Directory(root).absolute.path.replaceAll('\\', '/');
    if (target == null || target == cleanRoot) {
      res.statusCode = HttpStatus.forbidden;
      res.write(jsonEncode({'error': 'Cannot delete root or invalid path'}));
      return;
    }
    final type = await FileSystemEntity.type(target, followLinks: false);
    if (type == FileSystemEntityType.file) {
      await File(target).delete();
    } else if (type == FileSystemEntityType.directory) {
      await Directory(target).delete(recursive: false);
    } else {
      res.statusCode = HttpStatus.notFound;
      res.write(jsonEncode({'error': 'Item not found'}));
      return;
    }
    res.statusCode = HttpStatus.ok;
    res.write(jsonEncode({'ok': true}));
  }
}

/// Client used by Android to pair, share clipboard, and browse/transfer files.
class RemotePcClient {
  RemotePcClient({this.port = RemotePcServer.defaultPort});

  final int port;

  Future<RemotePcInfo?> fetchInfo(
    String host, {
    Duration timeout = const Duration(milliseconds: 1500),
  }) async {
    final json = await _jsonRequest(host, 'GET', '/api/remote/info', timeout);
    return json == null ? null : RemotePcInfo.fromJson(json);
  }

  /// Normalizes user-entered desktop host (strips optional `http://` scheme
  /// and trailing `:port`).
  static String normalizeHost(String raw) {
    var h = raw.trim();
    if (h.startsWith('http://')) {
      h = h.substring(7);
    } else if (h.startsWith('https://')) {
      h = h.substring(8);
    }
    final slash = h.indexOf('/');
    if (slash >= 0) h = h.substring(0, slash);
    final colon = h.indexOf(':');
    if (colon >= 0) h = h.substring(0, colon);
    return h.trim();
  }

  Future<({String token, String hostname, String sharedRootName, String? error})>
      pairDetailed(
    String host,
    String pin, {
    String deviceName = 'Phone',
    Duration timeout = const Duration(milliseconds: 3000),
  }) async {
    final trimmed = normalizeHost(host);
    if (trimmed.isEmpty) {
      return (token: '', hostname: '', sharedRootName: '', error: 'Enter PC IP.');
    }
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final uri = Uri(
        scheme: 'http',
        host: trimmed,
        port: port,
        path: '/api/remote/pair',
      );
      final req = await client.postUrl(uri).timeout(timeout);
      req.persistentConnection = false;
      final bytes = utf8.encode(
        jsonEncode({'pin': pin.trim(), 'deviceName': deviceName}),
      );
      req.headers.contentType = ContentType.json;
      req.contentLength = bytes.length;
      req.add(bytes);
      final res = await req.close().timeout(timeout);
      final text = await res.transform(utf8.decoder).join().timeout(timeout);
      final decoded = jsonDecode(text);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        final msg = decoded is Map<String, dynamic>
            ? (decoded['error'] as String?)
            : null;
        return (
          token: '',
          hostname: '',
          sharedRootName: '',
          error: msg ?? 'HTTP ${res.statusCode} from $trimmed:$port',
        );
      }
      if (decoded is! Map<String, dynamic>) {
        return (
          token: '',
          hostname: '',
          sharedRootName: '',
          error: 'Unexpected response from desktop.',
        );
      }
      final token = decoded['token'] as String?;
      if (token == null || token.isEmpty) {
        return (
          token: '',
          hostname: '',
          sharedRootName: '',
          error: 'Desktop did not return a pairing token.',
        );
      }
      return (
        token: token,
        hostname: decoded['hostname'] as String? ?? 'desktop',
        sharedRootName: decoded['sharedRootName'] as String? ?? 'Shared',
        error: null,
      );
    } on TimeoutException {
      return (
        token: '',
        hostname: '',
        sharedRootName: '',
        error: 'Timed out reaching $trimmed:$port. Check Wi-Fi / firewall.',
      );
    } on SocketException catch (e) {
      return (
        token: '',
        hostname: '',
        sharedRootName: '',
        error: 'Cannot reach $trimmed:$port (${e.message}).',
      );
    } catch (e) {
      return (
        token: '',
        hostname: '',
        sharedRootName: '',
        error: 'Pairing failed: $e',
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<({String token, String hostname, String sharedRootName})?> pair(
    String host,
    String pin, {
    String deviceName = 'Phone',
    Duration timeout = const Duration(milliseconds: 2500),
  }) async {
    final json = await _jsonRequest(
      host,
      'POST',
      '/api/remote/pair',
      timeout,
      body: {'pin': pin.trim(), 'deviceName': deviceName},
    );
    if (json == null) return null;
    final token = json['token'] as String?;
    if (token == null || token.isEmpty) return null;
    return (
      token: token,
      hostname: json['hostname'] as String? ?? 'desktop',
      sharedRootName: json['sharedRootName'] as String? ?? 'Shared',
    );
  }

  Future<bool> unpair(
    String host,
    String token, {
    Duration timeout = const Duration(milliseconds: 1500),
  }) async {
    final json = await _jsonRequest(
      host,
      'POST',
      '/api/remote/unpair',
      timeout,
      token: token,
    );
    return json?['ok'] == true;
  }

  Future<Map<String, dynamic>?> fetchSharedConfig(
    String host,
    String token, {
    Duration timeout = const Duration(milliseconds: 3000),
  }) =>
      _jsonRequest(
        host,
        'GET',
        '/api/remote/config',
        timeout,
        token: token,
      );

  Future<bool> pushSharedConfig(
    String host,
    String token,
    Map<String, dynamic> payload, {
    Duration timeout = const Duration(milliseconds: 3000),
  }) async {
    final json = await _jsonRequest(
      host,
      'POST',
      '/api/remote/config',
      timeout,
      token: token,
      body: payload,
    );
    return json?['ok'] == true;
  }

  Future<bool> pushDeviceState(
    String host,
    String token,
    Map<String, dynamic> payload, {
    Duration timeout = const Duration(milliseconds: 1500),
  }) async {
    final json = await _jsonRequest(
      host,
      'POST',
      '/api/remote/device-state',
      timeout,
      token: token,
      body: payload,
    );
    return json?['ok'] == true;
  }

  Future<String?> getClipboard(
    String host,
    String token, {
    Duration timeout = const Duration(milliseconds: 2000),
  }) async {
    final json = await _jsonRequest(
      host,
      'GET',
      '/api/remote/clipboard',
      timeout,
      token: token,
    );
    if (json == null) return null;
    return json['text'] as String? ?? '';
  }

  Future<bool> setClipboard(
    String host,
    String token,
    String text, {
    Duration timeout = const Duration(milliseconds: 2000),
  }) async {
    final json = await _jsonRequest(
      host,
      'POST',
      '/api/remote/clipboard',
      timeout,
      token: token,
      body: {'text': text},
    );
    return json?['ok'] == true;
  }

  Future<({String rootName, String path, List<RemoteFileEntry> entries})?>
      listFiles(
    String host,
    String token, {
    String path = '',
    Duration timeout = const Duration(milliseconds: 3000),
  }) async {
    final json = await _jsonRequest(
      host,
      'GET',
      '/api/remote/files',
      timeout,
      token: token,
      query: {'path': path},
    );
    if (json == null) return null;
    final rawEntries = json['entries'];
    final entries = rawEntries is List
        ? rawEntries
            .whereType<Map<String, dynamic>>()
            .map(RemoteFileEntry.fromJson)
            .toList(growable: false)
        : const <RemoteFileEntry>[];
    return (
      rootName: json['rootName'] as String? ?? 'Shared',
      path: json['path'] as String? ?? '',
      entries: entries,
    );
  }

  Future<bool> downloadFile(
    String host,
    String token,
    String remotePath,
    File destFile, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final trimmed = host.trim();
    if (trimmed.isEmpty || token.isEmpty) return false;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final uri = Uri(
        scheme: 'http',
        host: trimmed,
        port: port,
        path: '/api/remote/files/download',
        queryParameters: {'path': remotePath},
      );
      final req = await client.getUrl(uri).timeout(timeout);
      req.headers.set(RemotePcServer.tokenHeader, token);
      final res = await req.close().timeout(timeout);
      if (res.statusCode != HttpStatus.ok) return false;
      await destFile.parent.create(recursive: true);
      final sink = destFile.openWrite();
      await res.pipe(sink);
      return true;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  Future<bool> uploadFile(
    String host,
    String token,
    String remoteDir,
    String fileName,
    File localFile, {
    Duration timeout = const Duration(seconds: 120),
  }) async {
    final trimmed = host.trim();
    if (trimmed.isEmpty || token.isEmpty || !await localFile.exists()) {
      return false;
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final uri = Uri(
        scheme: 'http',
        host: trimmed,
        port: port,
        path: '/api/remote/files/upload',
        queryParameters: {
          'path': remoteDir,
          'name': sanitizeFileName(fileName),
        },
      );
      final req = await client.postUrl(uri).timeout(timeout);
      req.headers.set(RemotePcServer.tokenHeader, token);
      req.headers.contentType = ContentType.binary;
      req.contentLength = await localFile.length();
      await req.addStream(localFile.openRead());
      final res = await req.close().timeout(timeout);
      await res.drain<void>();
      return res.statusCode == HttpStatus.ok;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  Future<bool> mkdir(
    String host,
    String token,
    String path, {
    Duration timeout = const Duration(milliseconds: 2500),
  }) async {
    final json = await _jsonRequest(
      host,
      'POST',
      '/api/remote/files/mkdir',
      timeout,
      token: token,
      body: {'path': path},
    );
    return json?['ok'] == true;
  }

  Future<bool> deleteFile(
    String host,
    String token,
    String path, {
    Duration timeout = const Duration(milliseconds: 2500),
  }) async {
    final json = await _jsonRequest(
      host,
      'POST',
      '/api/remote/files/delete',
      timeout,
      token: token,
      body: {'path': path},
    );
    return json?['ok'] == true;
  }

  Future<bool> sendInput(
    String host,
    String token,
    Map<String, dynamic> event, {
    Duration timeout = const Duration(milliseconds: 1000),
  }) async {
    final json = await _jsonRequest(
      host,
      'POST',
      '/api/remote/input',
      timeout,
      token: token,
      body: event,
    );
    return json?['ok'] == true;
  }

  Future<Map<String, dynamic>?> _jsonRequest(
    String host,
    String method,
    String path,
    Duration timeout, {
    String? token,
    Map<String, dynamic>? body,
    Map<String, String>? query,
  }) async {
    final trimmed = normalizeHost(host);
    if (trimmed.isEmpty) return null;
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final uri = Uri(
        scheme: 'http',
        host: trimmed,
        port: port,
        path: path,
        queryParameters: query,
      );
      final req = await (method == 'POST'
              ? client.postUrl(uri)
              : client.getUrl(uri))
          .timeout(timeout);
      req.persistentConnection = false;
      if (token != null && token.isNotEmpty) {
        req.headers.set(RemotePcServer.tokenHeader, token);
      }
      if (body != null) {
        final bytes = utf8.encode(jsonEncode(body));
        req.headers.contentType = ContentType.json;
        req.contentLength = bytes.length;
        req.add(bytes);
      }
      final res = await req.close().timeout(timeout);
      final text = await res.transform(utf8.decoder).join().timeout(timeout);
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final decoded = jsonDecode(text);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
