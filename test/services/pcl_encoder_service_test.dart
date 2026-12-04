import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:wifi_printer_app/models/print_settings.dart';
import 'package:wifi_printer_app/services/pcl_encoder_service.dart';

void main() {
  group('PclEncoderService PackBits (TIFF Rev. 4.0 Mode 2)', () {
    test('round-trips empty, literal, run-length, mixed, and >128-byte runs losslessly', () {
      final cases = <Uint8List>[
        Uint8List(0),
        Uint8List.fromList([0xFF]),
        Uint8List.fromList([0x01, 0x02, 0x03, 0x04, 0x05]),
        Uint8List.fromList(List.filled(10, 0xAA)),
        Uint8List.fromList(List.filled(300, 0x00)),
        Uint8List.fromList([
          0x10, 0x20, 0x30,
          ...List.filled(50, 0xFF),
          0x01, 0x02,
          ...List.filled(135, 0x55),
          0x99, 0x99,
        ]),
        // 200 distinct-pattern literal bytes (>128 literal block split)
        Uint8List.fromList([for (var i = 0; i < 200; i++) i & 0xFF]),
      ];

      for (final original in cases) {
        final encoded = PclEncoderService.packBitsEncode(original);
        final decoded = PclEncoderService.packBitsDecode(encoded);
        expect(decoded, equals(original));
      }
    });

    test('compresses sparse monochrome rows drastically smaller than raw bytes', () {
      final row = Uint8List(600);
      row[10] = 0xFF;
      row[11] = 0x81;
      final compressed = PclEncoderService.packBitsEncode(row, 12);
      expect(compressed.length, lessThan(20));
    });
  });

  group('PclEncoderService PCL 5e stream structure', () {
    test('emits correct PCL 5e header, logical orientation (*r0F), PackBits (*b2M), and form feed', () {
      final page = img.Image(width: 64, height: 32, numChannels: 3);
      img.fill(page, color: img.ColorRgb8(255, 255, 255));
      // Draw a black bar in the middle so we trigger blank-row skip (*b#Y) + data
      img.fillRect(page, x1: 8, y1: 10, x2: 40, y2: 14, color: img.ColorRgb8(0, 0, 0));

      final settings = PrintSettings(
        copies: 3,
        paperSize: PaperSize.letter,
        layout: PageLayout.landscape,
        duplex: true,
        duplexBinding: DuplexBinding.shortEdge,
        dpi: 600,
      );

      final pcl = PclEncoderService.encodeDocument(
        pages: [page],
        settings: settings,
      );
      final latin = latin1.decode(pcl);

      expect(latin, startsWith('\x1BE')); // reset
      expect(latin, contains('\x1B&l2A')); // Letter paper code
      expect(latin, contains('\x1B&l1O')); // landscape
      expect(latin, contains('\x1B&l2S')); // duplex short-edge
      expect(latin, contains('\x1B&l3X')); // 3 copies
      expect(latin, contains('\x1B&u600D')); // unit of measure 600 dpi
      expect(latin, contains('\x1B&l0L')); // perforation skip off
      expect(latin, contains('\x1B&l0E')); // top margin 0
      expect(latin, contains('\x1B*t600R')); // 600 dpi raster
      expect(latin, contains('\x1B*r0F')); // logical raster presentation
      expect(latin, contains('\x1B*p0x0Y')); // logical origin (0,0)
      expect(latin, contains('\x1B*r64S')); // source width
      expect(latin, contains('\x1B*r15T')); // tightened to bottom ink row (y=14 -> 15 rows)
      expect(latin, contains('\x1B*b2M')); // PackBits compression
      expect(latin, contains('\x1B*b10Y')); // skipped 10 leading white rows!
      expect(latin, contains('\x1B*rC')); // end raster
      expect(latin, contains('\x0C')); // form feed
      expect(latin, endsWith('\x1BE')); // trailing reset

      // CRITICAL PCL 5e order check: paper size & orientation MUST precede
      // top-margin=0 (&l0E) and perforation-skip-off (&l0L) so the printer
      // does not reset margins back to 0.5" and clip the bottom of the page!
      final idxPaper = latin.indexOf('\x1B&l2A');
      final idxOrient = latin.indexOf('\x1B&l1O');
      final idxPerfOff = latin.indexOf('\x1B&l0L');
      final idxTopZero = latin.indexOf('\x1B&l0E');
      expect(idxPaper, lessThan(idxPerfOff));
      expect(idxOrient, lessThan(idxPerfOff));
      expect(idxPaper, lessThan(idxTopZero));
      expect(idxOrient, lessThan(idxTopZero));
    });

    test('encodeSinglePage streams monotonic row progress callbacks up to 1.0', () {
      final page = img.Image(width: 64, height: 100, numChannels: 3);
      img.fill(page, color: img.ColorRgb8(120, 120, 120));
      final ticks = <double>[];

      PclEncoderService.encodeSinglePage(
        page,
        PrintSettings(),
        onRowProgress: ticks.add,
      );

      expect(ticks.length, greaterThanOrEqualTo(10));
      expect(ticks.last, equals(1.0));
      for (var i = 1; i < ticks.length; i++) {
        expect(ticks[i], greaterThanOrEqualTo(ticks[i - 1]));
      }
    });

    test('does NOT double-filter page ranges when encoding already-selected pages', () {
      final p1 = img.Image(width: 16, height: 16, numChannels: 3);
      img.fill(p1, color: img.ColorRgb8(0, 0, 0));
      final p2 = img.Image(width: 16, height: 16, numChannels: 3);
      img.fill(p2, color: img.ColorRgb8(0, 0, 0));

      // Even though settings says custom page "5", encodeDocument must encode
      // ALL pages passed to it (2 pages -> 2 form feeds).
      final pcl = PclEncoderService.encodeDocument(
        pages: [p1, p2],
        settings: PrintSettings(
          pageRangeMode: PageRangeMode.custom,
          customPageRange: '5',
        ),
      );
      final formFeeds = pcl.where((b) => b == 0x0C).length;
      expect(formFeeds, equals(2));
    });

    test('treats completely transparent RGBA pixels as white (not black ink)', () {
      final transparent = img.Image(width: 16, height: 16, numChannels: 4);
      img.fill(transparent, color: img.ColorRgba8(0, 0, 0, 0));

      final pcl = PclEncoderService.encodeDocument(
        pages: [transparent],
        settings: PrintSettings(),
      );
      final latin = latin1.decode(pcl);
      // An all-transparent image has zero black pixels -> zero *b#W raster transfers!
      expect(latin, isNot(contains('W')));
    });

    test('generateTestPageBitmap builds a valid logical-sized diagnostic image', () {
      final settings = PrintSettings(dpi: 300, paperSize: PaperSize.a4);
      final (expectedW, expectedH) = settings.logicalCanvasPx;
      final testPage = PclEncoderService.generateTestPageBitmap(
        settings: settings,
        printerAddress: '192.168.1.1:9100',
      );
      expect(testPage.width, equals(expectedW));
      expect(testPage.height, equals(expectedH));
    });
  });
}
