import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:wifi_printer_app/models/print_settings.dart';
import 'package:wifi_printer_app/services/page_fitting_service.dart';

void main() {
  group('PageFittingService', () {
    test('fitToPage outputs exact logical canvas dimensions for portrait and landscape', () {
      final src = img.Image(width: 200, height: 100, numChannels: 3);
      img.fill(src, color: img.ColorRgb8(50, 50, 50));

      final portraitSettings = PrintSettings(dpi: 150, layout: PageLayout.portrait);
      final portraitFit = PageFittingService.fitToPage(src, portraitSettings);
      final (pw, ph) = portraitSettings.logicalCanvasPx;
      expect(portraitFit.width, equals(pw));
      expect(portraitFit.height, equals(ph));
      expect(portraitFit.height, greaterThan(portraitFit.width));

      final landscapeSettings = PrintSettings(dpi: 150, layout: PageLayout.landscape);
      final landscapeFit = PageFittingService.fitToPage(src, landscapeSettings);
      final (lw, lh) = landscapeSettings.logicalCanvasPx;
      expect(landscapeFit.width, equals(lw));
      expect(landscapeFit.height, equals(lh));
      expect(landscapeFit.width, greaterThan(landscapeFit.height));
    });

    test('customPercent > 100 scales and center-crops safely without crashing', () {
      final src = img.Image(width: 120, height: 180, numChannels: 3);
      img.fill(src, color: img.ColorRgb8(80, 80, 80));

      final settings = PrintSettings(
        dpi: 100,
        scaleMode: ScaleMode.customPercent,
        customScalePercent: 180,
      );
      final fitted = PageFittingService.fitToPage(src, settings);
      final (w, h) = settings.logicalCanvasPx;
      expect(fitted.width, equals(w));
      expect(fitted.height, equals(h));
    });

    test('composeSheets supports 1-up, 2-up, and 4-up N-up pagination', () {
      final pages = List.generate(5, (i) {
        final im = img.Image(width: 100, height: 140, numChannels: 3);
        img.fill(im, color: img.ColorRgb8(40 * i, 40 * i, 40 * i));
        return im;
      });

      final oneUp = PageFittingService.composeSheets(
        pages,
        PrintSettings(dpi: 100, pagesPerSheet: 1),
      );
      expect(oneUp, hasLength(5));

      final twoUp = PageFittingService.composeSheets(
        pages,
        PrintSettings(dpi: 100, pagesPerSheet: 2),
      );
      expect(twoUp, hasLength(3)); // ceil(5 / 2) = 3

      final fourUp = PageFittingService.composeSheets(
        pages,
        PrintSettings(dpi: 100, pagesPerSheet: 4),
      );
      expect(fourUp, hasLength(2)); // ceil(5 / 4) = 2
    });

    test('fitToPage keeps safe mechanical top/bottom margins even when margins is none (no clipping)', () {
      // Solid black tall photo (aspect ratio matching A4)
      final src = img.Image(width: 400, height: 600, numChannels: 3);
      img.fill(src, color: img.ColorRgb8(0, 0, 0));

      final settings = PrintSettings(
        dpi: 150,
        margins: 'none',
        scaleMode: ScaleMode.fitToPrintableArea,
      );
      final fitted = PageFittingService.fitToPage(src, settings);

      // Top 0.16" (~24px at 150dpi) and bottom 0.16" MUST stay white so the
      // HP LaserJet 1320's unprintable mechanical edges never crop the photo.
      expect(fitted.getPixel(fitted.width ~/ 2, 0).r, equals(255));
      expect(fitted.getPixel(fitted.width ~/ 2, fitted.height - 1).r, equals(255));
      // Center of the photo is pure black.
      expect(fitted.getPixel(fitted.width ~/ 2, fitted.height ~/ 2).r, equals(0));
    });

    test('fillPage fills the entire printable box edge-to-edge', () {
      // Wide 2:1 dark image on Portrait A4: Fit leaves white top/bottom, Fill fills top-to-bottom.
      final wide = img.Image(width: 400, height: 200, numChannels: 3);
      img.fill(wide, color: img.ColorRgb8(10, 10, 10));

      final settings = PrintSettings(
        dpi: 100,
        margins: 'default',
        scaleMode: ScaleMode.fillPage,
      );
      final filled = PageFittingService.fitToPage(wide, settings);
      // 0.5" top margin at 100dpi = 50px -> pixel at y=55 should be dark (filled!)
      expect(filled.getPixel(filled.width ~/ 2, 55).r, lessThan(40));
      expect(filled.getPixel(filled.width ~/ 2, filled.height - 55).r, lessThan(40));
    });

    test('blends transparent RGBA pixels cleanly onto white paper', () {
      final transparent = img.Image(width: 40, height: 40, numChannels: 4);
      img.fill(transparent, color: img.ColorRgba8(0, 0, 0, 0));

      final fitted = PageFittingService.fitToPage(
        transparent,
        PrintSettings(dpi: 72),
      );
      final centerPixel = fitted.getPixel(fitted.width ~/ 2, fitted.height ~/ 2);
      expect(centerPixel.r, equals(255));
      expect(centerPixel.g, equals(255));
      expect(centerPixel.b, equals(255));
    });
  });
}
