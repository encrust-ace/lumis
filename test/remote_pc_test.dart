import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lumis/core/engine/remote_pc_service.dart';

void main() {
  group('RemotePcService', () {
    test('resolveSafePath blocks directory traversal outside shared root', () {
      const root = '/tmp/lumis_share';
      expect(resolveSafePath(root, ''), '/tmp/lumis_share');
      expect(resolveSafePath(root, 'docs/a.txt'), '/tmp/lumis_share/docs/a.txt');
      expect(resolveSafePath(root, '../etc/passwd'), isNull);
      expect(resolveSafePath(root, 'docs/../../secret'), isNull);
    });

    test('sanitizeFileName strips path separators and unsafe names', () {
      expect(sanitizeFileName('a/b\\c.txt'), 'a_b_c.txt');
      expect(sanitizeFileName('..'), 'file');
      expect(sanitizeFileName('  '), 'file');
    });

    test('server handles PIN pairing, clipboard, and full file transfer',
        () async {
      final tmpRoot = await Directory.systemTemp.createTemp('lumis_remote_');
      final downloadDir = await Directory.systemTemp.createTemp('lumis_dl_');
      String clipboard = 'initial text';
      String? activePin;
      final pairedDevices = <PairedDevice>[];

      final server = RemotePcServer(
        port: 41895,
        pinProvider: () => activePin,
        validTokensProvider: () =>
            pairedDevices.map((d) => d.token).toList(growable: false),
        sharedRootProvider: () => tmpRoot.path,
        onGetClipboard: () async => clipboard,
        onSetClipboard: (text) async => clipboard = text,
        onDevicePaired: (device) async {
          activePin = null;
          pairedDevices.add(device);
        },
      );
      await server.start();

      try {
        final client = RemotePcClient(port: 41895);

        // Unauthorized & pairing closed when no PIN is active
        expect(await client.getClipboard('127.0.0.1', 'wrong'), isNull);
        expect(await client.pair('127.0.0.1', '654321'), isNull);

        // Open pairing mode with a fresh PIN
        activePin = '654321';
        expect(await client.pair('127.0.0.1', '000000'), isNull);

        // Pair with valid PIN -> PIN auto-closes & device gets its own token
        final paired = await client.pair(
          '127.0.0.1',
          '654321',
          deviceName: 'Galaxy S25',
        );
        expect(paired, isNotNull);
        expect(activePin, isNull);
        expect(pairedDevices.single.name, 'Galaxy S25');
        final token = paired!.token;

        // Clipboard 2-way
        expect(await client.getClipboard('127.0.0.1', token), 'initial text');
        expect(
          await client.setClipboard('127.0.0.1', token, 'hello from phone'),
          isTrue,
        );
        expect(clipboard, 'hello from phone');

        // mkdir
        expect(await client.mkdir('127.0.0.1', token, 'notes'), isTrue);

        // Upload
        final srcFile = File('${downloadDir.path}/send.txt');
        await srcFile.writeAsString('Lumis file transfer test');
        expect(
          await client.uploadFile(
            '127.0.0.1',
            token,
            'notes',
            'send.txt',
            srcFile,
          ),
          isTrue,
        );

        // List
        final listed = await client.listFiles('127.0.0.1', token, path: 'notes');
        expect(listed, isNotNull);
        expect(listed!.entries.length, 1);
        expect(listed.entries.first.name, 'send.txt');

        // Download
        final destFile = File('${downloadDir.path}/received.txt');
        expect(
          await client.downloadFile(
            '127.0.0.1',
            token,
            'notes/send.txt',
            destFile,
          ),
          isTrue,
        );
        expect(await destFile.readAsString(), 'Lumis file transfer test');

        // Delete
        expect(
          await client.deleteFile('127.0.0.1', token, 'notes/send.txt'),
          isTrue,
        );
        expect(
          await client.deleteFile('127.0.0.1', token, 'notes'),
          isTrue,
        );
      } finally {
        await server.stop();
        await tmpRoot.delete(recursive: true);
        await downloadDir.delete(recursive: true);
      }
    });
  });
}
