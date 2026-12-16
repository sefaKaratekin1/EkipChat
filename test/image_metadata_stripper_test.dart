import 'dart:typed_data';

import 'package:ekip_chat/services/image_metadata_stripper.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ImageMetadataStripper', () {
    test('strips JPEG APP1 EXIF/GPS and COM segments while keeping JFIF and SOS', () {
      final jpegWithExif = Uint8List.fromList([
        0xFF, 0xD8, // SOI
        0xFF, 0xE0, 0x00, 0x06, 0x4A, 0x46, 0x49, 0x46, // APP0 JFIF
        0xFF, 0xE1, 0x00, 0x08, 0x45, 0x78, 0x69, 0x66, 0x00, 0x00, // APP1 EXIF
        0xFF, 0xFE, 0x00, 0x05, 0x41, 0x42, 0x43, // COM
        0xFF, 0xDA, 0x00, 0x04, 0x11, 0x22, 0xFF, 0xD9, // SOS + data + EOI
      ]);

      final stripped = ImageMetadataStripper.strip(jpegWithExif);
      expect(stripped, equals(Uint8List.fromList([
        0xFF, 0xD8,
        0xFF, 0xE0, 0x00, 0x06, 0x4A, 0x46, 0x49, 0x46,
        0xFF, 0xDA, 0x00, 0x04, 0x11, 0x22, 0xFF, 0xD9,
      ])));
    });

    test('strips PNG eXIf and tEXt chunks while keeping IHDR and IEND', () {
      Uint8List chunk(String type, List<int> data) {
        final out = Uint8List(12 + data.length);
        ByteData.sublistView(out, 0, 4).setUint32(0, data.length, Endian.big);
        out.setRange(4, 8, type.codeUnits);
        out.setRange(8, 8 + data.length, data);
        return out;
      }

      final builder = BytesBuilder()
        ..add(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        ..add(chunk('IHDR', [1, 2, 3, 4]))
        ..add(chunk('eXIf', [9, 8, 7]))
        ..add(chunk('tEXt', [0x47, 0x50, 0x53]))
        ..add(chunk('IEND', []));

      final stripped = ImageMetadataStripper.strip(builder.toBytes());
      final expected = BytesBuilder()
        ..add(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        ..add(chunk('IHDR', [1, 2, 3, 4]))
        ..add(chunk('IEND', []));

      expect(stripped, equals(expected.toBytes()));
    });

    test('strips WebP EXIF chunk and clears VP8X EXIF/XMP flags', () {
      Uint8List webpChunk(String fourCc, List<int> data) {
        final padded = data.length + (data.length.isOdd ? 1 : 0);
        final out = Uint8List(8 + padded);
        out.setRange(0, 4, fourCc.codeUnits);
        ByteData.sublistView(out, 4, 8).setUint32(0, data.length, Endian.little);
        out.setRange(8, 8 + data.length, data);
        return out;
      }

      final vp8x = webpChunk('VP8X', [0x0C, 0, 0, 0, 0, 0, 0, 0, 0, 0]);
      final vp8 = webpChunk('VP8 ', [0xAA, 0xBB, 0xCC, 0xDD]);
      final exif = webpChunk('EXIF', [0x45, 0x78, 0x69, 0x66]);

      final payloadLen = 4 + vp8x.length + vp8.length + exif.length;
      final input = BytesBuilder()
        ..add('RIFF'.codeUnits)
        ..add(Uint8List(4)..buffer.asByteData().setUint32(0, payloadLen, Endian.little))
        ..add('WEBP'.codeUnits)
        ..add(vp8x)
        ..add(vp8)
        ..add(exif);

      final stripped = ImageMetadataStripper.strip(input.toBytes());
      final outFourCc = String.fromCharCodes(stripped.sublist(8, 12));
      expect(outFourCc, equals('WEBP'));
      expect(stripped[20] & 0x0C, equals(0)); // EXIF/XMP bits cleared in VP8X
      expect(stripped.length, equals(12 + vp8x.length + vp8.length));
    });

    test('returns unknown or short bytes untouched', () {
      final raw = Uint8List.fromList([1, 2, 3, 4, 5]);
      expect(ImageMetadataStripper.strip(raw), equals(raw));
    });
  });
}
