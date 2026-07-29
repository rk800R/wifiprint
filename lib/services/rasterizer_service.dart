import 'dart:io';
import 'package:image/image.dart' as img;
import 'package:pdfx/pdfx.dart';

import '../models/file_type.dart';
import '../models/print_settings.dart';

/// A single rendered page, as a decoded RGB pixel buffer plus its
/// dimensions. This is the common currency between "however the file got
/// rendered" and the PCL encoder — the encoder never needs to know if a
/// page came from a JPEG, a PDF, or a rasterized Markdown widget tree.
class RasterPage {
  final img.Image bitmap;
  RasterPage(this.bitmap);
}

/// Thrown when a file's own bytes are corrupt/unreadable, distinct from
/// "unsupported format" (which is caught earlier by FileValidatorService).
/// PRODUCT PRINCIPLE: better not to print than to print wrong — if
/// rasterization fails or looks suspect, surface the failure, don't
/// silently emit a blank/garbled page.
class RasterizationException implements Exception {
  final String message;
  RasterizationException(this.message);
  @override
  String toString() => 'RasterizationException: $message';
}

class RasterizerService {
  /// Entry point used by the print pipeline. Dispatches to the correct
  /// strategy based on file extension, per the single source of truth in
  /// file_type.dart.
  ///
  /// Applies page range filtering after rasterization so that only the
  /// pages the user actually wants are passed to the PCL encoder.
  static Future<List<RasterPage>> rasterize({
    required String filePath,
    required SupportedFileType fileType,
    required PrintSettings settings,
  }) async {
    final List<RasterPage> allPages;
    switch (fileType.strategy) {
      case RenderStrategy.directRaster:
        allPages = await _rasterizeDirectImage(filePath);
      case RenderStrategy.widgetRender:
        allPages = await _rasterizeWidgetBased(filePath, fileType, settings);
      case RenderStrategy.rejected:
        // Should be unreachable — FileValidatorService must reject these
        // before they ever reach the queue. Defensive check only.
        throw RasterizationException(
          '${fileType.displayLabel} cannot be rendered. This file should '
          'have been rejected at the file-picker stage.',
        );
    }

    // Apply page range filtering so the PCL encoder only processes
    // the pages the user actually wants to print.
    return _applyPageRange(allPages, settings);
  }

  /// Filters pages according to the page range settings.
  /// For single-page formats like images/SVG this is a no-op.
  static List<RasterPage> _applyPageRange(
    List<RasterPage> pages,
    PrintSettings settings,
  ) {
    switch (settings.pageRangeMode) {
      case PageRangeMode.all:
        return pages;
      case PageRangeMode.oddOnly:
        return [
          for (var i = 0; i < pages.length; i++)
            if ((i + 1).isOdd) pages[i],
        ];
      case PageRangeMode.evenOnly:
        return [
          for (var i = 0; i < pages.length; i++)
            if ((i + 1).isEven) pages[i],
        ];
      case PageRangeMode.custom:
        final indices = _parsePageRangeString(
          settings.customPageRange,
          pages.length,
        );
        return [for (final i in indices) pages[i - 1]];
    }
  }

  /// Parses strings like "1-5,8,11-13" into a sorted, deduped list of
  /// 1-indexed page numbers, clamped to [1, totalPages].
  static List<int> _parsePageRangeString(String input, int totalPages) {
    final result = <int>{};
    for (final part in input.split(',')) {
      final trimmed = part.trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.contains('-')) {
        final bounds = trimmed.split('-');
        if (bounds.length != 2) continue;
        final start = int.tryParse(bounds[0].trim());
        final end = int.tryParse(bounds[1].trim());
        if (start == null || end == null) continue;
        for (var i = start; i <= end; i++) {
          if (i >= 1 && i <= totalPages) result.add(i);
        }
      } else {
        final page = int.tryParse(trimmed);
        if (page != null && page >= 1 && page <= totalPages) {
          result.add(page);
        }
      }
    }
    final sorted = result.toList()..sort();
    return sorted;
  }

  // ---------------------------------------------------------------------
  // Tier 1: direct raster decode (PNG/JPEG/BMP/GIF/WEBP/TIFF)
  // ---------------------------------------------------------------------
  static Future<List<RasterPage>> _rasterizeDirectImage(
    String filePath,
  ) async {
    final bytes = await File(filePath).readAsBytes();
    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      throw RasterizationException(
        'Could not decode image file — it may be corrupt.',
      );
    }
    // Single-page by definition for static raster images.
    return [RasterPage(decoded)];
  }

  // ---------------------------------------------------------------------
  // Tier 2: widget-tree render, then rasterize
  // ---------------------------------------------------------------------
  static Future<List<RasterPage>> _rasterizeWidgetBased(
    String filePath,
    SupportedFileType fileType,
    PrintSettings settings,
  ) async {
    switch (fileType.extension) {
      case 'pdf':
        return _rasterizePdf(filePath, settings);
      case 'svg':
        return [await _rasterizeSvg(filePath, settings)];
      case 'md':
        return _rasterizeMarkdown(filePath, settings);
      case 'csv':
        return _rasterizeCsv(filePath, settings);
      case 'txt':
      case 'log':
      case 'json':
      case 'dart':
      case 'py':
      case 'js':
      case 'xml':
      case 'yaml':
      case 'yml':
        return _rasterizePlainText(filePath, settings);
      default:
        throw RasterizationException(
          'No renderer wired up yet for .${fileType.extension} — '
          'AGENT TODO: implement this branch or move the extension back '
          'to RenderStrategy.rejected in file_type.dart.',
        );
    }
  }

  /// PDF -> page bitmaps via pdfx. This is the most mature path since
  /// pdfx wraps native PDF rendering (pdfium) rather than reimplementing
  /// layout in Dart.
  static Future<List<RasterPage>> _rasterizePdf(
    String filePath,
    PrintSettings settings,
  ) async {
    final document = await PdfDocument.openFile(filePath);
    final pages = <RasterPage>[];
    try {
      final (targetWidthPt, targetHeightPt) = settings.pageDimensionsPt;
      // Render at the chosen DPI: points -> pixels = pt / 72 * dpi.
      final pxWidth = (targetWidthPt / 72 * settings.dpi).round();
      final pxHeight = (targetHeightPt / 72 * settings.dpi).round();

      for (var i = 1; i <= document.pagesCount; i++) {
        final page = await document.getPage(i);
        final rendered = await page.render(
          width: pxWidth.toDouble(),
          height: pxHeight.toDouble(),
          format: PdfPageImageFormat.png,
        );
        await page.close();
        if (rendered == null) {
          throw RasterizationException('Failed to render PDF page $i.');
        }
        final decoded = img.decodePng(rendered.bytes);
        if (decoded == null) {
          throw RasterizationException(
            'PDF page $i rendered but could not be decoded.',
          );
        }
        pages.add(RasterPage(decoded));
      }
    } finally {
      await document.close();
    }
    return pages;
  }

  /// SVG -> single bitmap. Uses flutter_svg's picture provider + a
  /// PictureRecorder canvas (offscreen, no widget tree needed) so this
  /// works even when called from a background isolate-adjacent context.
  ///
  /// AGENT TODO: flutter_svg's API surface changes between versions —
  /// verify against the pinned version in pubspec.yaml
  /// (loadPicture / SvgPicture / vector_graphics APIs differ).
  static Future<RasterPage> _rasterizeSvg(
    String filePath,
    PrintSettings settings,
  ) async {
    final (targetWidthPt, targetHeightPt) = settings.pageDimensionsPt;
    final pxWidth = (targetWidthPt / 72 * settings.dpi).round();
    final pxHeight = (targetHeightPt / 72 * settings.dpi).round();

    // Pseudocode-level outline — fill in with the pinned flutter_svg API:
    //   final loader = SvgFileLoader(File(filePath));
    //   final pictureInfo = await vg.loadPicture(loader, null);
    //   final recorder = ui.PictureRecorder();
    //   final canvas = Canvas(recorder);
    //   canvas.drawPicture(pictureInfo.picture);
    //   final picture = recorder.endRecording();
    //   final uiImage = await picture.toImage(pxWidth, pxHeight);
    //   final byteData = await uiImage.toByteData(format: ui.ImageByteFormat.png);
    //   final decoded = img.decodePng(byteData!.buffer.asUint8List())!;
    //   return RasterPage(decoded);
    throw UnimplementedError(
      'AGENT TODO: wire up flutter_svg rasterization here. '
      'Target canvas: ${pxWidth}x$pxHeight px.',
    );
  }

  /// Markdown -> paginated bitmaps. Requires actually building the
  /// Markdown widget tree (via flutter_markdown) inside an offstage
  /// RepaintBoundary, measuring content height against the page height,
  /// and slicing into multiple pages if content overflows one page.
  ///
  /// AGENT TODO: this needs a real widget-capture helper — see
  /// widgets/offscreen_render_helper.dart for the RepaintBoundary
  /// capture utility this should call into. Pagination logic (splitting
  /// one long widget into N page-sized bitmaps) is the trickiest part —
  /// simplest correct approach is rendering into a very tall canvas once,
  /// then slicing that tall bitmap into page-height chunks.
  static Future<List<RasterPage>> _rasterizeMarkdown(
    String filePath,
    PrintSettings settings,
  ) async {
    throw UnimplementedError(
      'AGENT TODO: render Markdown via flutter_markdown into an offscreen '
      'RepaintBoundary, then slice into page-height chunks using '
      'sliceTallBitmapIntoPages() below.',
    );
  }

  /// CSV -> a real Table/DataGrid widget, rasterized the same way as
  /// Markdown (widget tree -> tall bitmap -> sliced into pages).
  static Future<List<RasterPage>> _rasterizeCsv(
    String filePath,
    PrintSettings settings,
  ) async {
    throw UnimplementedError(
      'AGENT TODO: parse with package:csv, render as a Table widget, '
      'rasterize + slice into pages.',
    );
  }

  /// Plain text / code files -> monospace Text widget, paginated by line
  /// count rather than pixel-slicing (simpler and more reliable for pure
  /// text: measure how many lines fit per page at a given font size, then
  /// chunk the line list accordingly instead of rendering one giant
  /// canvas and cutting it — avoids splitting a line of text in half at a
  /// page boundary).
  static Future<List<RasterPage>> _rasterizePlainText(
    String filePath,
    PrintSettings settings,
  ) async {
    throw UnimplementedError(
      'AGENT TODO: read file as UTF-8 text, paginate by measured line '
      'height (see utils/text_pagination.dart), render each page\'s lines '
      'via an offscreen RepaintBoundary, decode to img.Image.',
    );
  }

  // ---------------------------------------------------------------------
  // Shared helper: slice one tall rendered bitmap into page-sized chunks.
  // Used by Markdown/CSV/HTML-family renderers that produce one
  // continuous flow rather than natively paginated content.
  // ---------------------------------------------------------------------
  static List<img.Image> sliceTallBitmapIntoPages(
    img.Image tallBitmap,
    int pageHeightPx,
  ) {
    final pages = <img.Image>[];
    var y = 0;
    while (y < tallBitmap.height) {
      final sliceHeight = (y + pageHeightPx > tallBitmap.height)
          ? tallBitmap.height - y
          : pageHeightPx;
      final slice = img.copyCrop(
        tallBitmap,
        x: 0,
        y: y,
        width: tallBitmap.width,
        height: sliceHeight,
      );
      pages.add(slice);
      y += pageHeightPx;
    }
    return pages;
  }
}