import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Minimal pure-Dart ZIP reader for CBZ/EPUB on the Vita.
///
/// Only reads the central directory up front and decompresses one entry at a
/// time, so large manga archives do not sit in the Vita's 256 MB of RAM.
class ZipEntry {
  final String name;
  final int flags;
  final int method;
  final int compressedSize;
  final int uncompressedSize;
  final int localOffset;

  const ZipEntry({
    required this.name,
    required this.flags,
    required this.method,
    required this.compressedSize,
    required this.uncompressedSize,
    required this.localOffset,
  });

  bool get isDirectory => name.endsWith('/');

  String get extension {
    final slash = name.lastIndexOf('/');
    final base = slash >= 0 ? name.substring(slash + 1) : name;
    final dot = base.lastIndexOf('.');
    return dot >= 0 ? base.substring(dot + 1).toLowerCase() : '';
  }
}

class ZipFormatException implements Exception {
  final String message;
  const ZipFormatException(this.message);
  @override
  String toString() => message;
}

class ZipReader {
  final RandomAccessFile _raf;
  final int _size;
  final List<ZipEntry> entries;
  final Map<String, ZipEntry> _byName;

  ZipReader._(this._raf, this._size, this.entries)
      : _byName = {for (final e in entries) e.name: e};

  static ZipReader open(String path) {
    final raf = File(path).openSync();
    try {
      final size = raf.lengthSync();
      if (size < 22) throw const ZipFormatException('Not a ZIP archive');
      final tailStart = size > 65557 ? size - 65557 : 0;
      raf.setPositionSync(tailStart);
      final tail = raf.readSync(size - tailStart);
      var eocd = -1;
      for (var i = tail.length - 22; i >= 0; i--) {
        if (tail[i] == 0x50 &&
            tail[i + 1] == 0x4b &&
            tail[i + 2] == 0x05 &&
            tail[i + 3] == 0x06) {
          eocd = i;
          break;
        }
      }
      if (eocd < 0) throw const ZipFormatException('ZIP end record not found');
      final bd = ByteData.sublistView(tail);
      final total = bd.getUint16(eocd + 10, Endian.little);
      final cdSize = bd.getUint32(eocd + 12, Endian.little);
      final cdOffset = bd.getUint32(eocd + 16, Endian.little);
      if (cdOffset == 0xFFFFFFFF || cdSize == 0xFFFFFFFF || total == 0xFFFF) {
        throw const ZipFormatException('ZIP64 archives are not supported');
      }
      if (cdOffset + cdSize > size) {
        throw const ZipFormatException('ZIP central directory is out of range');
      }
      raf.setPositionSync(cdOffset);
      final cd = raf.readSync(cdSize);
      final cb = ByteData.sublistView(cd);
      final entries = <ZipEntry>[];
      var p = 0;
      for (var i = 0; i < total; i++) {
        if (p + 46 > cd.length ||
            cb.getUint32(p, Endian.little) != 0x02014b50) {
          throw const ZipFormatException('Invalid ZIP central directory');
        }
        final flags = cb.getUint16(p + 8, Endian.little);
        final method = cb.getUint16(p + 10, Endian.little);
        final comp = cb.getUint32(p + 20, Endian.little);
        final uncomp = cb.getUint32(p + 24, Endian.little);
        final nameLen = cb.getUint16(p + 28, Endian.little);
        final extraLen = cb.getUint16(p + 30, Endian.little);
        final commentLen = cb.getUint16(p + 32, Endian.little);
        final local = cb.getUint32(p + 42, Endian.little);
        final nameEnd = p + 46 + nameLen;
        if (nameEnd > cd.length) {
          throw const ZipFormatException('Truncated ZIP entry name');
        }
        final nameBytes = cd.sublist(p + 46, nameEnd);
        final name = (flags & 0x800) != 0
            ? utf8.decode(nameBytes, allowMalformed: true)
            : latin1.decode(nameBytes, allowInvalid: true);
        entries.add(ZipEntry(
          name: name,
          flags: flags,
          method: method,
          compressedSize: comp,
          uncompressedSize: uncomp,
          localOffset: local,
        ));
        p = nameEnd + extraLen + commentLen;
      }
      return ZipReader._(raf, size, entries);
    } catch (_) {
      raf.closeSync();
      rethrow;
    }
  }

  ZipEntry? find(String name) => _byName[name];

  Uint8List readEntry(ZipEntry entry) {
    if (entry.compressedSize == 0xFFFFFFFF ||
        entry.uncompressedSize == 0xFFFFFFFF) {
      throw const ZipFormatException('ZIP64 entry is not supported');
    }
    if (entry.localOffset + 30 > _size) {
      throw const ZipFormatException('ZIP entry header is out of range');
    }
    _raf.setPositionSync(entry.localOffset);
    final lh = _raf.readSync(30);
    if (lh.length < 30) {
      throw const ZipFormatException('Truncated ZIP local header');
    }
    final lb = ByteData.sublistView(lh);
    if (lb.getUint32(0, Endian.little) != 0x04034b50) {
      throw const ZipFormatException('Invalid ZIP local header');
    }
    final nameLen = lb.getUint16(26, Endian.little);
    final extraLen = lb.getUint16(28, Endian.little);
    final dataStart = entry.localOffset + 30 + nameLen + extraLen;
    if (dataStart + entry.compressedSize > _size) {
      throw const ZipFormatException('ZIP entry data is out of range');
    }
    _raf.setPositionSync(dataStart);
    final packed = _raf.readSync(entry.compressedSize);
    if (packed.length != entry.compressedSize) {
      throw const ZipFormatException('Truncated ZIP entry data');
    }
    Uint8List out;
    if (entry.method == 0) {
      out = packed;
    } else if (entry.method == 8) {
      final decoded = ZLibCodec(raw: true).decode(packed);
      out = Uint8List.fromList(decoded);
    } else {
      throw ZipFormatException(
          'Unsupported ZIP compression method ${entry.method}');
    }
    return out;
  }

  Uint8List read(String name) {
    final e = _byName[name];
    if (e == null) throw ZipFormatException('Missing entry: $name');
    return readEntry(e);
  }

  void close() {
    _raf.closeSync();
  }
}
