import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:wifi_printer_app/models/file_type.dart';
import 'package:wifi_printer_app/models/print_settings.dart';
import 'package:wifi_printer_app/services/rasterizer_service.dart';

void main() {
  group('RasterizerService.sliceTallBitmapIntoPages', () {
    test('snaps page cuts to a white gap instead of slicing a dark content band', () {
      // 100px wide, 220px tall; white everywhere except a dark text band at y=95..105
      final tall = img.Image(width: 100, height: 220, numChannels: 3);
      img.fill(tall, color: img.ColorRgb8(255, 255, 255));
      img.fillRect(tall, x1: 10, y1: 95, x2: 90, y2: 105, color: img.ColorRgb8(0, 0, 0));

      // Nominal cut at y=100 falls right inside the dark band; smart slicer
      // should snap up to y=94 (pure white row) so the entire band moves to page 2!
      final pages = RasterizerService.sliceTallBitmapIntoPages(tall, 100);
      expect(pages.length, greaterThanOrEqualTo(2));

      // Verify page 1 has NO dark pixels in rows 94..99 (was NOT split mid-band)
      final p1 = pages.first;
      for (var y = 94; y < p1.height; y++) {
        expect(p1.getPixel(50, y).r, equals(255));
      }
    });
  });

  group('RasterizerService end-to-end format rendering', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('wifiprint_raster_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('rasterizes direct PNG image and throws clearly when page range yields 0 pages', () async {
      final pngFile = File('${tempDir.path}/sample.png');
      final sample = img.Image(width: 80, height: 60, numChannels: 3);
      img.fill(sample, color: img.ColorRgb8(20, 40, 200));
      await pngFile.writeAsBytes(img.encodePng(sample));

      final pages = await RasterizerService.rasterize(
        filePath: pngFile.path,
        fileType: kSupportedFileTypes['png']!,
        settings: PrintSettings(),
      );
      expect(pages, hasLength(1));
      expect(pages.first.bitmap.width, equals(80));
      expect(pages.first.bitmap.height, equals(60));

      // Selecting "even pages only" for a 1-page image must fail loudly
      expect(
        () => RasterizerService.rasterize(
          filePath: pngFile.path,
          fileType: kSupportedFileTypes['png']!,
          settings: PrintSettings(pageRangeMode: PageRangeMode.evenOnly),
        ),
        throwsA(isA<RasterizationException>()),
      );
    });

    testWidgets('rasterizes plain text, CSV, SVG, and Markdown documents cleanly', (tester) async {
      await tester.runAsync(() async {
        // 1. Plain text (multi-page)
        final txtFile = File('${tempDir.path}/notes.txt');
        await txtFile.writeAsString(
          List.generate(120, (i) => 'Line ${i + 1}: Hello HP LaserJet 1320 WiFi Printer!').join('\n'),
        );
        final txtPages = await RasterizerService.rasterize(
          filePath: txtFile.path,
          fileType: kSupportedFileTypes['txt']!,
          settings: PrintSettings(dpi: 150),
        );
        expect(txtPages.length, greaterThanOrEqualTo(2));
        expect(txtPages.first.bitmap.width, greaterThan(100));

        // 2. CSV spreadsheet
        final csvFile = File('${tempDir.path}/budget.csv');
        await csvFile.writeAsString(
          'Item,Category,Amount\n'
          'Paper Ream,Supplies,1200\n'
          'Toner Cartridge,Supplies,4500\n'
          'USB Cable,Hardware,350\n',
        );
        final csvPages = await RasterizerService.rasterize(
          filePath: csvFile.path,
          fileType: kSupportedFileTypes['csv']!,
          settings: PrintSettings(dpi: 150),
        );
        expect(csvPages, hasLength(1));
        expect(csvPages.first.bitmap.width, greaterThan(100));

        // 3. SVG vector graphic
        final svgFile = File('${tempDir.path}/icon.svg');
        await svgFile.writeAsString(
          '<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100" viewBox="0 0 100 100">'
          '<rect x="10" y="10" width="80" height="80" fill="#000000"/>'
          '</svg>',
        );
        final svgPages = await RasterizerService.rasterize(
          filePath: svgFile.path,
          fileType: kSupportedFileTypes['svg']!,
          settings: PrintSettings(dpi: 150),
        );
        expect(svgPages, hasLength(1));
        // Center of the black SVG rect should render dark!
        final center = svgPages.first.bitmap.getPixel(
          svgPages.first.bitmap.width ~/ 2,
          svgPages.first.bitmap.height ~/ 2,
        );
        expect(center.r, lessThan(40));

        // 4. Markdown document
        final mdFile = File('${tempDir.path}/readme.md');
        await mdFile.writeAsString(
          '# Project Summary\n\n'
          'This is **bold** and *italic* text with `inline code`.\n\n'
          '- Item one\n- Item two\n',
        );
        final mdPages = await RasterizerService.rasterize(
          filePath: mdFile.path,
          fileType: kSupportedFileTypes['md']!,
          settings: PrintSettings(dpi: 150),
        );
        expect(mdPages, isNotEmpty);
        expect(mdPages.first.bitmap.width, greaterThan(100));
      });
    });
  });
}
