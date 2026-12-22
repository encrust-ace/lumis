import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lumis/core/drivers/ddp_packet.dart';

void main() {
  group('DdpPacket', () {
    test('encode and decode round-trips header and RGB payload', () {
      final payload = Uint8List.fromList([255, 128, 64, 10, 20, 30]);
      final original = DdpPacket(
        flags: DdpPacket.version1Flag | DdpPacket.pushFlag,
        sequence: 7,
        dataType: DdpPacket.dataTypeRgb8,
        destinationId: DdpPacket.defaultDestinationId,
        offset: 120,
        payload: payload,
      );

      final wire = original.encode();
      expect(wire.length, DdpPacket.headerSize + payload.length);

      final decoded = DdpPacket.decode(wire);
      expect(decoded.version, 1);
      expect(decoded.isPush, isTrue);
      expect(decoded.sequence, 7);
      expect(decoded.dataType, DdpPacket.dataTypeRgb8);
      expect(decoded.destinationId, 1);
      expect(decoded.offset, 120);
      expect(decoded.payload, payload);
    });

    test('decode throws on truncated packet', () {
      expect(
        () => DdpPacket.decode(Uint8List(4)),
        throwsFormatException,
      );
    });
  });

  group('DdpFramer', () {
    test('fragments large RGB frames and sets PUSH only on final packet', () {
      // 600 pixels = 1800 bytes -> 2 datagrams with maxPayloadBytes = 1440.
      final rgb = Uint8List(600 * 3);
      for (var i = 0; i < rgb.length; i++) {
        rgb[i] = i % 256;
      }
      final framer = DdpFramer(maxPayloadBytes: 1440);
      final packets = framer.frameRgb(rgb);

      expect(packets.length, 2);
      expect(packets[0].offset, 0);
      expect(packets[0].payload.length, 1440);
      expect(packets[0].isPush, isFalse);
      expect(packets[0].sequence, 1);

      expect(packets[1].offset, 1440);
      expect(packets[1].payload.length, 360);
      expect(packets[1].isPush, isTrue);
      expect(packets[1].sequence, 2);
    });

    test('sequence numbers wrap from 15 back to 1', () {
      final framer = DdpFramer();
      final rgb = Uint8List(3);
      final seqs = <int>[];
      for (var i = 0; i < 17; i++) {
        seqs.add(framer.frameRgb(rgb).single.sequence);
      }
      expect(seqs.take(15).toList(), List.generate(15, (i) => i + 1));
      expect(seqs[15], 1);
      expect(seqs[16], 2);
    });
  });
}
