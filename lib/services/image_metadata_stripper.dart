import 'dart:typed_data';

/// Pure-Dart image metadata scrubber (EXIF, GPS, camera tags, XMP, ICC, comments)
/// for JPEG, PNG, and WebP images. Works identically on Android, iOS, and Web.
class ImageMetadataStripper {
  ImageMetadataStripper._();

  static const Set<String> _strippedPngChunks = {
    'eXIf',
    'tEXt',
    'zTXt',
    'iTXt',
    'tIME',
  };

  /// Strips sensitive metadata blocks while preserving image pixel data intact.
  /// Returns the original bytes untouched if the format is unrecognized or malformed.
  static Uint8List strip(Uint8List input) {
    if (input.length < 12) return input;
    try {
      if (_isJpeg(input)) return _stripJpeg(input);
      if (_isPng(input)) return _stripPng(input);
      if (_isWebp(input)) return _stripWebp(input);
      return input;
    } catch (_) {
      return input;
    }
  }

  static bool _isJpeg(Uint8List b) => b[0] == 0xFF && b[1] == 0xD8;

  static bool _isPng(Uint8List b) =>
      b.length >= 8 &&
      b[0] == 0x89 &&
      b[1] == 0x50 &&
      b[2] == 0x4E &&
      b[3] == 0x47 &&
      b[4] == 0x0D &&
      b[5] == 0x0A &&
      b[6] == 0x1A &&
      b[7] == 0x0A;

  static bool _isWebp(Uint8List b) =>
      b.length >= 12 &&
      b[0] == 0x52 &&
      b[1] == 0x49 &&
      b[2] == 0x46 &&
      b[3] == 0x46 &&
      b[8] == 0x57 &&
      b[9] == 0x45 &&
      b[10] == 0x42 &&
      b[11] == 0x50;

  static Uint8List _stripJpeg(Uint8List input) {
    final out = BytesBuilder(copy: false);
    out.add(const [0xFF, 0xD8]);

    var i = 2;
    var removedAny = false;
    while (i < input.length) {
      if (input[i] != 0xFF) return input;
      while (i < input.length && input[i] == 0xFF) {
        i++;
      }
      if (i >= input.length) break;

      final marker = input[i];
      i++;

      // End of Image
      if (marker == 0xD9) {
        out.add(const [0xFF, 0xD9]);
        return removedAny ? out.toBytes() : input;
      }

      // Start of Scan: copy compressed entropy stream + trailing EOI verbatim
      if (marker == 0xDA) {
        out.add(const [0xFF, 0xDA]);
        out.add(Uint8List.sublistView(input, i));
        return removedAny ? out.toBytes() : input;
      }

      // Standalone markers without payload length
      if (marker == 0x00 || marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) {
        out.add([0xFF, marker]);
        continue;
      }

      if (i + 2 > input.length) return input;
      final segLen = ByteData.sublistView(input, i, i + 2).getUint16(0, Endian.big);
      if (segLen < 2 || i + segLen > input.length) return input;

      // APP1..APP15 (0xE1..0xEF) hold EXIF/GPS/XMP/ICC; 0xFE is COM comment
      final shouldStrip = (marker >= 0xE1 && marker <= 0xEF) || marker == 0xFE;
      if (shouldStrip) {
        removedAny = true;
      } else {
        out.add([0xFF, marker]);
        out.add(Uint8List.sublistView(input, i, i + segLen));
      }
      i += segLen;
    }

    return removedAny ? out.toBytes() : input;
  }

  static Uint8List _stripPng(Uint8List input) {
    final out = BytesBuilder(copy: false);
    out.add(Uint8List.sublistView(input, 0, 8));

    var i = 8;
    var removedAny = false;
    while (i + 12 <= input.length) {
      final chunkLen = ByteData.sublistView(input, i, i + 4).getUint32(0, Endian.big);
      final totalLen = 12 + chunkLen;
      if (i + totalLen > input.length) return input;

      final type = String.fromCharCodes(Uint8List.sublistView(input, i + 4, i + 8));
      if (_strippedPngChunks.contains(type)) {
        removedAny = true;
      } else {
        out.add(Uint8List.sublistView(input, i, i + totalLen));
      }
      i += totalLen;
      if (type == 'IEND') break;
    }

    return removedAny ? out.toBytes() : input;
  }

  static Uint8List _stripWebp(Uint8List input) {
    final chunks = <Uint8List>[];
    var i = 12;
    var removedAny = false;

    while (i + 8 <= input.length) {
      final fourCc = String.fromCharCodes(Uint8List.sublistView(input, i, i + 4));
      final payloadLen = ByteData.sublistView(input, i + 4, i + 8).getUint32(0, Endian.little);
      final paddedLen = payloadLen + (payloadLen.isOdd ? 1 : 0);
      final totalLen = 8 + paddedLen;
      if (i + totalLen > input.length) return input;

      if (fourCc == 'EXIF' || fourCc == 'XMP ') {
        removedAny = true;
      } else if (fourCc == 'VP8X' && payloadLen >= 1) {
        final copy = Uint8List.fromList(Uint8List.sublistView(input, i, i + totalLen));
        // Clear XMP (bit 2 = 0x04) and EXIF (bit 3 = 0x08) flags
        copy[8] = copy[8] & ~0x0C;
        chunks.add(copy);
      } else {
        chunks.add(Uint8List.sublistView(input, i, i + totalLen));
      }
      i += totalLen;
    }

    if (!removedAny) return input;

    var payloadTotal = 4; // 'WEBP'
    for (final c in chunks) {
      payloadTotal += c.length;
    }

    final result = Uint8List(8 + payloadTotal);
    result[0] = 0x52;
    result[1] = 0x49;
    result[2] = 0x46;
    result[3] = 0x46;
    ByteData.sublistView(result, 4, 8).setUint32(0, payloadTotal, Endian.little);
    result[8] = 0x57;
    result[9] = 0x45;
    result[10] = 0x42;
    result[11] = 0x50;

    var offset = 12;
    for (final c in chunks) {
      result.setRange(offset, offset + c.length, c);
      offset += c.length;
    }
    return result;
  }
}
