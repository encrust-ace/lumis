import 'dart:typed_data';

/// Distributed Display Protocol (DDP) v1 framing over UDP port 4048.
///
/// Header layout (10 bytes, big-endian):
/// - Byte 0: Flags (`VV` version=01 in bits 7-6, `T` timecode, `S` storage,
///           `R` reply, `Q` query, `P` push in bit 0)
/// - Byte 1: Sequence (bits 3..0, wraps 1..15; 0 = ignore sequence)
/// - Byte 2: Data type (`0x01` = standard 8-bit RGB; bit 3..0 bits/pixel, etc.)
/// - Byte 3: Output ID (`0x01` = default display device, `0xFF` = all)
/// - Bytes 4..7: Offset in bytes (uint32 big-endian)
/// - Bytes 8..9: Data length in bytes (uint16 big-endian)
class DdpPacket {
  const DdpPacket({
    required this.flags,
    required this.sequence,
    required this.dataType,
    required this.destinationId,
    required this.offset,
    required this.payload,
  });

  static const int defaultPort = 4048;
  static const int headerSize = 10;

  /// Maximum RGB bytes per UDP datagram to avoid IP fragmentation on Wi-Fi MTU 1500.
  /// 480 pixels * 3 bytes = 1440 bytes (standard WLED/LedFx DDP chunk size).
  static const int maxPayloadBytes = 1440;

  static const int version1Flag = 0x40; // 0100_0000
  static const int pushFlag = 0x01; // 0000_0001
  static const int queryFlag = 0x02;
  static const int replyFlag = 0x04;
  static const int storageFlag = 0x08;
  static const int timecodeFlag = 0x10;

  static const int dataTypeRgb8 = 0x01;
  static const int defaultDestinationId = 0x01;

  final int flags;
  final int sequence;
  final int dataType;
  final int destinationId;
  final int offset;
  final Uint8List payload;

  bool get isPush => (flags & pushFlag) != 0;
  int get version => (flags >> 6) & 0x03;

  /// Encodes this packet into a wire-ready UDP payload.
  Uint8List encode() {
    final buffer = Uint8List(headerSize + payload.length);
    final header = ByteData.sublistView(buffer, 0, headerSize);
    header.setUint8(0, flags & 0xFF);
    header.setUint8(1, sequence & 0x0F);
    header.setUint8(2, dataType & 0xFF);
    header.setUint8(3, destinationId & 0xFF);
    header.setUint32(4, offset, Endian.big);
    header.setUint16(8, payload.length, Endian.big);
    buffer.setRange(headerSize, buffer.length, payload);
    return buffer;
  }

  /// Decodes a raw UDP datagram into a [DdpPacket].
  factory DdpPacket.decode(Uint8List bytes) {
    if (bytes.length < headerSize) {
      throw FormatException(
        'DDP packet too short: expected >= $headerSize bytes, got ${bytes.length}',
      );
    }
    final header = ByteData.sublistView(bytes, 0, headerSize);
    final length = header.getUint16(8, Endian.big);
    if (bytes.length < headerSize + length) {
      throw FormatException(
        'DDP payload truncated: header claims $length bytes, buffer has ${bytes.length - headerSize}',
      );
    }
    return DdpPacket(
      flags: header.getUint8(0),
      sequence: header.getUint8(1) & 0x0F,
      dataType: header.getUint8(2),
      destinationId: header.getUint8(3),
      offset: header.getUint32(4, Endian.big),
      payload: Uint8List.fromList(bytes.sublist(headerSize, headerSize + length)),
    );
  }
}

/// Stateful DDP frame fragmenter that emits MTU-safe UDP datagrams with
/// wrapping sequence numbers (1..15) and sets the PUSH flag only on the
/// final packet of each frame.
class DdpFramer {
  DdpFramer({
    this.maxPayloadBytes = DdpPacket.maxPayloadBytes,
    this.destinationId = DdpPacket.defaultDestinationId,
    this.dataType = DdpPacket.dataTypeRgb8,
  }) : assert(maxPayloadBytes > 0 && maxPayloadBytes % 3 == 0);

  final int maxPayloadBytes;
  final int destinationId;
  final int dataType;

  int _sequence = 0;

  int _nextSequence() {
    _sequence = (_sequence % 15) + 1;
    return _sequence;
  }

  /// Splits packed RGB bytes (`[r0, g0, b0, r1, g1, b1, ...]`) into one or more
  /// [DdpPacket]s ready for UDP dispatch.
  List<DdpPacket> frameRgb(
    Uint8List rgbBytes, {
    int startOffsetBytes = 0,
  }) {
    if (rgbBytes.isEmpty) {
      return [
        DdpPacket(
          flags: DdpPacket.version1Flag | DdpPacket.pushFlag,
          sequence: _nextSequence(),
          dataType: dataType,
          destinationId: destinationId,
          offset: startOffsetBytes,
          payload: Uint8List(0),
        ),
      ];
    }

    final packets = <DdpPacket>[];
    var cursor = 0;
    while (cursor < rgbBytes.length) {
      final remaining = rgbBytes.length - cursor;
      final chunkLen = remaining > maxPayloadBytes ? maxPayloadBytes : remaining;
      final isLast = cursor + chunkLen >= rgbBytes.length;
      final flags = DdpPacket.version1Flag | (isLast ? DdpPacket.pushFlag : 0);

      packets.add(
        DdpPacket(
          flags: flags,
          sequence: _nextSequence(),
          dataType: dataType,
          destinationId: destinationId,
          offset: startOffsetBytes + cursor,
          payload: Uint8List.sublistView(rgbBytes, cursor, cursor + chunkLen),
        ),
      );
      cursor += chunkLen;
    }
    return packets;
  }
}
