import 'package:image/image.dart' as img;
import '../models/print_settings.dart';

/// Resizes every rendered page to exactly match the physical page's
/// pixel dimensions at settings.dpi. Without this, a source image's
/// native pixel size gets sent straight to the PCL encoder, which
/// tells the printer those pixels are settings.dpi-per-inch — a
/// 1080px-wide screenshot at 600dpi is only 1.8" wide on an 8.27" A4
/// page. That's the "prints on 10% of the page" bug.
class PageFittingService {
  static const int _assumedSourceDpi = 96;

  static img.Image fitToPage(img.Image source, PrintSettings settings) {
    final (pageWidthPt, pageHeightPt) = settings.pageDimensionsPt;
    final canvasWidthPx = (pageWidthPt / 72 * settings.dpi).round();
    final canvasHeightPx = (pageHeightPt / 72 * settings.dpi).round();

    final canvas = img.Image(
      width: canvasWidthPx,
      height: canvasHeightPx,
      numChannels: 3,
    );
    img.fill(canvas, color: img.ColorRgb8(255, 255, 255));

    final marginPx = _marginPx(settings, canvasWidthPx, canvasHeightPx);
    final printableWidth = canvasWidthPx - marginPx.horizontal;
    final printableHeight = canvasHeightPx - marginPx.vertical;

    late int targetWidth;
    late int targetHeight;

    switch (settings.scaleMode) {
      case ScaleMode.fitToPrintableArea:
        final scale = _fitScale(
          source.width,
          source.height,
          printableWidth,
          printableHeight,
        );
        targetWidth = (source.width * scale).round();
        targetHeight = (source.height * scale).round();

      case ScaleMode.actualSize:
        final physicalWidthIn = source.width / _assumedSourceDpi;
        final physicalHeightIn = source.height / _assumedSourceDpi;
        targetWidth = (physicalWidthIn * settings.dpi).round();
        targetHeight = (physicalHeightIn * settings.dpi).round();
        if (targetWidth > printableWidth || targetHeight > printableHeight) {
          final scale = _fitScale(
            targetWidth,
            targetHeight,
            printableWidth,
            printableHeight,
          );
          targetWidth = (targetWidth * scale).round();
          targetHeight = (targetHeight * scale).round();
        }

      case ScaleMode.customPercent:
        final pct = settings.customScalePercent / 100.0;
        final scale = _fitScale(
              source.width,
              source.height,
              printableWidth,
              printableHeight,
            ) *
            pct;
        targetWidth = (source.width * scale).round();
        targetHeight = (source.height * scale).round();
    }

    final resized = img.copyResize(
      source,
      width: targetWidth.clamp(1, canvasWidthPx),
      height: targetHeight.clamp(1, canvasHeightPx),
      interpolation: img.Interpolation.average,
    );

    final offsetX = marginPx.left + ((printableWidth - resized.width) ~/ 2);
    final offsetY = marginPx.top + ((printableHeight - resized.height) ~/ 2);

    img.compositeImage(canvas, resized, dstX: offsetX, dstY: offsetY);
    return canvas;
  }

  static double _fitScale(int srcW, int srcH, int boundW, int boundH) {
    final scaleW = boundW / srcW;
    final scaleH = boundH / srcH;
    return scaleW < scaleH ? scaleW : scaleH;
  }

  static ({int left, int top, int right, int bottom, int horizontal, int vertical})
      _marginPx(PrintSettings settings, int canvasW, int canvasH) {
    final marginIn = switch (settings.margins) {
      'none' => 0.0,
      'minimum' => 0.2,
      _ => 0.5,
    };
    final marginPx = (marginIn * settings.dpi).round();
    return (
      left: marginPx,
      top: marginPx,
      right: marginPx,
      bottom: marginPx,
      horizontal: marginPx * 2,
      vertical: marginPx * 2,
    );
  }
}