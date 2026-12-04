import 'dart:math' as math;
import 'package:image/image.dart' as img;
import '../models/print_settings.dart';

/// Resizes and composes rendered pages to match the target physical paper's
/// PCL 5e logical dimensions at [PrintSettings.dpi], including safe hardware
/// printable margins, scaling modes (Fit / Fill / Actual / Custom %),
/// transparent-pixel flattening onto white paper, and N-up (1, 2, 4) layout.
class PageFittingService {
  static const int defaultImageSourceDpi = 96;

  /// Fits a single source page onto a full logical sheet canvas at
  /// [settings.dpi].
  static img.Image fitToPage(
    img.Image source,
    PrintSettings settings, {
    int? sourceDpi,
  }) {
    final (canvasWidthPx, canvasHeightPx) = settings.logicalCanvasPx;
    final canvas = _whiteCanvas(canvasWidthPx, canvasHeightPx);

    final marginPx = _marginPx(settings);
    final printableWidth =
        (canvasWidthPx - marginPx.horizontal).clamp(1, canvasWidthPx);
    final printableHeight =
        (canvasHeightPx - marginPx.vertical).clamp(1, canvasHeightPx);

    _drawIntoBox(
      canvas: canvas,
      source: source,
      boxX: marginPx.left,
      boxY: marginPx.top,
      boxWidth: printableWidth,
      boxHeight: printableHeight,
      settings: settings,
      sourceDpi: sourceDpi ?? defaultImageSourceDpi,
    );

    return canvas;
  }

  /// Composes a list of source pages into physical sheet sides, applying
  /// [PrintSettings.pagesPerSheet] (1, 2, or 4 pages per sheet), safe
  /// printable margins, and scaling.
  static List<img.Image> composeSheets(
    List<img.Image> pages,
    PrintSettings settings, {
    int? sourceDpi,
  }) {
    if (pages.isEmpty) return const [];
    final nUp = settings.pagesPerSheet;
    if (nUp <= 1) {
      return [
        for (final p in pages) fitToPage(p, settings, sourceDpi: sourceDpi),
      ];
    }

    final (canvasW, canvasH) = settings.logicalCanvasPx;
    final margin = _marginPx(settings);
    final printableW = (canvasW - margin.horizontal).clamp(1, canvasW);
    final printableH = (canvasH - margin.vertical).clamp(1, canvasH);
    final gutter = (0.12 * settings.dpi).round().clamp(4, 96);

    final sheets = <img.Image>[];
    final step = nUp == 4 ? 4 : 2;

    for (var i = 0; i < pages.length; i += step) {
      final canvas = _whiteCanvas(canvasW, canvasH);
      final batch = pages.sublist(i, (i + step).clamp(0, pages.length));

      if (step == 2) {
        final isPortraitSheet = canvasH >= canvasW;
        if (isPortraitSheet) {
          final cellW = printableW;
          final cellH = ((printableH - gutter) ~/ 2).clamp(1, printableH);
          for (var j = 0; j < batch.length; j++) {
            final cellY = margin.top + j * (cellH + gutter);
            _drawAutoOrientedCell(
              canvas: canvas,
              source: batch[j],
              cellX: margin.left,
              cellY: cellY,
              cellW: cellW,
              cellH: cellH,
              fillCell: settings.scaleMode == ScaleMode.fillPage,
            );
          }
        } else {
          final cellW = ((printableW - gutter) ~/ 2).clamp(1, printableW);
          final cellH = printableH;
          for (var j = 0; j < batch.length; j++) {
            final cellX = margin.left + j * (cellW + gutter);
            _drawAutoOrientedCell(
              canvas: canvas,
              source: batch[j],
              cellX: cellX,
              cellY: margin.top,
              cellW: cellW,
              cellH: cellH,
              fillCell: settings.scaleMode == ScaleMode.fillPage,
            );
          }
        }
      } else {
        final cellW = ((printableW - gutter) ~/ 2).clamp(1, printableW);
        final cellH = ((printableH - gutter) ~/ 2).clamp(1, printableH);
        for (var j = 0; j < batch.length; j++) {
          final col = j % 2;
          final row = j ~/ 2;
          final cellX = margin.left + col * (cellW + gutter);
          final cellY = margin.top + row * (cellH + gutter);
          _drawAutoOrientedCell(
            canvas: canvas,
            source: batch[j],
            cellX: cellX,
            cellY: cellY,
            cellW: cellW,
            cellH: cellH,
            fillCell: settings.scaleMode == ScaleMode.fillPage,
          );
        }
      }

      sheets.add(canvas);
    }

    return sheets;
  }

  static void _drawAutoOrientedCell({
    required img.Image canvas,
    required img.Image source,
    required int cellX,
    required int cellY,
    required int cellW,
    required int cellH,
    required bool fillCell,
  }) {
    final scaleNormal = _fitScale(source.width, source.height, cellW, cellH);
    final scaleRotated = _fitScale(source.height, source.width, cellW, cellH);

    // Rotate 90° CCW if that yields a substantially larger fit (>15% bigger).
    final prepared = scaleRotated > scaleNormal * 1.15
        ? img.copyRotate(source, angle: -90)
        : source;

    if (fillCell) {
      final scale = _fillScale(prepared.width, prepared.height, cellW, cellH);
      final targetW = (prepared.width * scale).round().clamp(1, 32768);
      final targetH = (prepared.height * scale).round().clamp(1, 32768);
      final cropped = _resizeAndCenterCrop(
        prepared,
        targetW: targetW,
        targetH: targetH,
        maxW: cellW,
        maxH: cellH,
      );
      final dstX = cellX + ((cellW - cropped.width) ~/ 2);
      final dstY = cellY + ((cellH - cropped.height) ~/ 2);
      _compositeOntoWhite(canvas, cropped, dstX: dstX, dstY: dstY);
      return;
    }

    final scale = _fitScale(prepared.width, prepared.height, cellW, cellH);
    final targetW = (prepared.width * scale).round().clamp(1, cellW);
    final targetH = (prepared.height * scale).round().clamp(1, cellH);

    final resized = _fastResize(prepared, width: targetW, height: targetH);
    final dstX = cellX + ((cellW - resized.width) ~/ 2);
    final dstY = cellY + ((cellH - resized.height) ~/ 2);
    _compositeOntoWhite(canvas, resized, dstX: dstX, dstY: dstY);
  }

  static void _drawIntoBox({
    required img.Image canvas,
    required img.Image source,
    required int boxX,
    required int boxY,
    required int boxWidth,
    required int boxHeight,
    required PrintSettings settings,
    required int sourceDpi,
  }) {
    late int targetWidth;
    late int targetHeight;

    switch (settings.scaleMode) {
      case ScaleMode.fitToPrintableArea:
        // Fits 100% of source inside printable box — NEVER crops.
        final scale = _fitScale(
          source.width,
          source.height,
          boxWidth,
          boxHeight,
        );
        targetWidth = (source.width * scale).round().clamp(1, boxWidth);
        targetHeight = (source.height * scale).round().clamp(1, boxHeight);

      case ScaleMode.fillPage:
        // Fills the entire printable box edge-to-edge (clean centered crop).
        final scale = _fillScale(
          source.width,
          source.height,
          boxWidth,
          boxHeight,
        );
        targetWidth = (source.width * scale).round().clamp(1, 32768);
        targetHeight = (source.height * scale).round().clamp(1, 32768);

      case ScaleMode.actualSize:
        final physicalWidthIn = source.width / sourceDpi;
        final physicalHeightIn = source.height / sourceDpi;
        targetWidth = (physicalWidthIn * settings.dpi).round().clamp(1, 32768);
        targetHeight = (physicalHeightIn * settings.dpi).round().clamp(1, 32768);
        if (targetWidth > boxWidth || targetHeight > boxHeight) {
          final scale = _fitScale(
            targetWidth,
            targetHeight,
            boxWidth,
            boxHeight,
          );
          targetWidth = (targetWidth * scale).round().clamp(1, boxWidth);
          targetHeight = (targetHeight * scale).round().clamp(1, boxHeight);
        }

      case ScaleMode.customPercent:
        final pct = settings.customScalePercent.clamp(10, 400) / 100.0;
        final baseScale = _fitScale(
          source.width,
          source.height,
          boxWidth,
          boxHeight,
        );
        final scale = baseScale * pct;
        targetWidth = (source.width * scale).round().clamp(1, 32768);
        targetHeight = (source.height * scale).round().clamp(1, 32768);
    }

    final img.Image resized;
    if (targetWidth > boxWidth || targetHeight > boxHeight) {
      resized = _resizeAndCenterCrop(
        source,
        targetW: targetWidth,
        targetH: targetHeight,
        maxW: boxWidth,
        maxH: boxHeight,
      );
    } else {
      resized = _fastResize(source, width: targetWidth, height: targetHeight);
    }

    final offsetX = boxX + ((boxWidth - resized.width) ~/ 2);
    final offsetY = boxY + ((boxHeight - resized.height) ~/ 2);
    _compositeOntoWhite(canvas, resized, dstX: offsetX, dstY: offsetY);
  }

  /// Crops the corresponding source region BEFORE resizing when output exceeds
  /// [maxW] x [maxH], avoiding wasted RAM & CPU from upscaling pixels that
  /// would immediately be cropped away!
  static img.Image _resizeAndCenterCrop(
    img.Image source, {
    required int targetW,
    required int targetH,
    required int maxW,
    required int maxH,
  }) {
    final outW = math.min(targetW, maxW).clamp(1, maxW);
    final outH = math.min(targetH, maxH).clamp(1, maxH);

    // Map the visible centered output rectangle back into source coordinates.
    final visibleFracW = outW / targetW;
    final visibleFracH = outH / targetH;
    final srcCropW = (source.width * visibleFracW).round().clamp(1, source.width);
    final srcCropH = (source.height * visibleFracH).round().clamp(1, source.height);
    final srcCropX = ((source.width - srcCropW) ~/ 2).clamp(0, source.width - 1);
    final srcCropY = ((source.height - srcCropH) ~/ 2).clamp(0, source.height - 1);

    final croppedSrc = img.copyCrop(
      source,
      x: srcCropX,
      y: srcCropY,
      width: srcCropW,
      height: srcCropH,
    );
    return _fastResize(croppedSrc, width: outW, height: outH);
  }

  /// Chooses fast bilinear interpolation when upscaling or gently scaling, and
  /// area-averaging only when downscaling significantly (>2x) — up to 5x faster
  /// at 600 DPI with crisp quality.
  static img.Image _fastResize(
    img.Image src, {
    required int width,
    required int height,
  }) {
    if (src.width == width && src.height == height) {
      return src;
    }
    final downscaleFactor =
        math.max(src.width / math.max(width, 1), src.height / math.max(height, 1));
    final interp = downscaleFactor > 2.0
        ? img.Interpolation.average
        : img.Interpolation.linear;
    return img.copyResize(
      src,
      width: width,
      height: height,
      interpolation: interp,
    );
  }

  static img.Image _whiteCanvas(int width, int height) {
    final canvas = img.Image(
      width: width,
      height: height,
      numChannels: 3,
    );
    img.fill(canvas, color: img.ColorRgb8(255, 255, 255));
    return canvas;
  }

  /// Composites [src] onto white [dst], alpha-blending semi-transparent pixels
  /// against white using flat byte access so transparent PNGs/SVGs/PDFs never
  /// render black and compositing stays fast.
  static void _compositeOntoWhite(
    img.Image dst,
    img.Image src, {
    required int dstX,
    required int dstY,
  }) {
    if (!src.hasAlpha) {
      img.compositeImage(
        dst,
        src,
        dstX: dstX,
        dstY: dstY,
        blend: img.BlendMode.direct,
      );
      return;
    }

    final srcBytes = src.getBytes(order: img.ChannelOrder.rgba);
    final w = src.width;
    final h = src.height;
    final dstW = dst.width;
    final dstH = dst.height;

    for (var y = 0; y < h; y++) {
      final dy = dstY + y;
      if (dy < 0 || dy >= dstH) continue;
      var offset = y * w * 4;
      for (var x = 0; x < w; x++) {
        final dx = dstX + x;
        final r = srcBytes[offset];
        final g = srcBytes[offset + 1];
        final b = srcBytes[offset + 2];
        final a = srcBytes[offset + 3];
        offset += 4;
        if (dx < 0 || dx >= dstW || a == 0) continue;
        if (a == 255) {
          dst.setPixelRgb(dx, dy, r, g, b);
        } else {
          final inv = 255 - a;
          dst.setPixelRgb(
            dx,
            dy,
            (r * a + 255 * inv) ~/ 255,
            (g * a + 255 * inv) ~/ 255,
            (b * a + 255 * inv) ~/ 255,
          );
        }
      }
    }
  }

  static double _fitScale(int srcW, int srcH, int boundW, int boundH) {
    if (srcW <= 0 || srcH <= 0) return 1.0;
    final scaleW = boundW / srcW;
    final scaleH = boundH / srcH;
    return scaleW < scaleH ? scaleW : scaleH;
  }

  static double _fillScale(int srcW, int srcH, int boundW, int boundH) {
    if (srcW <= 0 || srcH <= 0) return 1.0;
    final scaleW = boundW / srcW;
    final scaleH = boundH / srcH;
    return scaleW > scaleH ? scaleW : scaleH;
  }

  static ({int left, int top, int right, int bottom, int horizontal, int vertical})
      _marginPx(PrintSettings settings) {
    // Remember: logical canvas X=0 is already inset by hardwareUnprintableMarginIn (~1/6")
    // horizontally, while logical Y=0 starts at the physical top edge.
    // physicalMarginIn is always >= 0.18" so top/bottom NEVER enter the
    // HP LaserJet 1320's unprintable mechanical border (fixing top/bottom crop!).
    final desiredIn = settings.physicalMarginIn;
    const hwIn = PrintSettings.hardwareUnprintableMarginIn;
    final extraHorizontalIn = (desiredIn - hwIn).clamp(0.0, 2.0);
    final verticalIn = desiredIn;

    final leftRight = (extraHorizontalIn * settings.dpi).round();
    final topBottom = (verticalIn * settings.dpi).round();

    return (
      left: leftRight,
      top: topBottom,
      right: leftRight,
      bottom: topBottom,
      horizontal: leftRight * 2,
      vertical: topBottom * 2,
    );
  }
}
