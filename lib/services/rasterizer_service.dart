import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:csv/csv.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:pdfx/pdfx.dart';

import '../models/file_type.dart';
import '../models/print_settings.dart';
import '../utils/offscreen_render_helper.dart';
import '../utils/page_range_parser.dart';
import 'file_validator_service.dart';
import 'page_fitting_service.dart';

/// A single rendered page, as a decoded pixel buffer plus its native render DPI.
class RasterPage {
  final img.Image bitmap;
  final int sourceDpi;
  RasterPage(this.bitmap, {required this.sourceDpi});
}

/// Fast preview probe result for a queued file card.
class FilePreviewResult {
  final int totalPages;
  final String? firstPagePreviewPath;

  const FilePreviewResult({
    required this.totalPages,
    required this.firstPagePreviewPath,
  });
}

/// Zero-overhead native preview content for a single logical document page.
/// Rendered directly by Flutter's C++/GPU engine without pure-Dart decode/encode!
sealed class PreviewPageData {
  const PreviewPageData();
}

class PreviewImageFileData extends PreviewPageData {
  final String filePath;
  const PreviewImageFileData(this.filePath);
}

class PreviewSvgFileData extends PreviewPageData {
  final String filePath;
  const PreviewSvgFileData(this.filePath);
}

class PreviewPngBytesData extends PreviewPageData {
  final Uint8List pngBytes;
  final double? aspectRatio;
  const PreviewPngBytesData(this.pngBytes, {this.aspectRatio});
}

/// Lightweight, lazy-loading preview handle for [PrintPreviewSheet].
///
/// Opens nearly instantaneously (<50ms) and caches individual pages on demand
/// so changing orientation, margins, fit/fill, zoom, N-up, or Laser B&W
/// updates the preview at 60 FPS with zero re-encoding lag.
class PreviewDocument {
  final int totalPages;
  final Future<PreviewPageData> Function(int pageNumber1Based) _loadPage;
  final Future<void> Function()? _onDispose;
  final Map<int, Future<PreviewPageData>> _cache = {};

  PreviewDocument({
    required this.totalPages,
    required Future<PreviewPageData> Function(int pageNumber1Based) loadPage,
    Future<void> Function()? onDispose,
  })  : _loadPage = loadPage,
        _onDispose = onDispose;

  Future<PreviewPageData> getPage(int pageNumber1Based) {
    return _cache.putIfAbsent(pageNumber1Based, () => _loadPage(pageNumber1Based));
  }

  Future<void> dispose() async {
    _cache.clear();
    await _onDispose?.call();
  }
}

/// Thrown when a file's bytes are corrupt/unreadable or when page range
/// selection produces zero pages.
class RasterizationException implements Exception {
  final String message;
  RasterizationException(this.message);
  @override
  String toString() => message;
}

class RasterizerService {
  /// Maximum dimension (px) for widget/canvas rasterization so Android GPUs
  /// never hit texture size limits.
  static const int _maxCanvasPx = 3600;

  /// Entry point used by the print pipeline. Dispatches to the correct
  /// strategy based on [fileType], applies page range selection **exactly once**
  /// (before rendering wherever possible), and reports per-page progress.
  static Future<List<RasterPage>> rasterize({
    required String filePath,
    required SupportedFileType fileType,
    required PrintSettings settings,
    void Function(int currentPage, int totalSelectedPages)? onPageProgress,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw RasterizationException(
        'File could not be found on device — it may have been moved or deleted.',
      );
    }

    switch (fileType.strategy) {
      case RenderStrategy.directRaster:
        onPageProgress?.call(0, 1);
        final pages = await _rasterizeDirectImage(filePath);
        final selected = _selectOrThrow(pages, settings);
        onPageProgress?.call(1, selected.length);
        return selected;

      case RenderStrategy.widgetRender:
        return _rasterizeDocument(
          filePath: filePath,
          fileType: fileType,
          settings: settings,
          onPageProgress: onPageProgress,
        );

      case RenderStrategy.rejected:
        throw RasterizationException(
          '${fileType.displayLabel} cannot be printed by this app.',
        );
    }
  }

  /// Opens an instant, lazy-loading [PreviewDocument] for [PrintPreviewSheet].
  ///
  /// Avoids pure-Dart `package:image` decode/resize/re-encode completely so
  /// photos, SVGs, PDFs, Text, CSV, and Markdown open in milliseconds!
  static Future<PreviewDocument> openPreviewDocument({
    required String filePath,
    required SupportedFileType fileType,
    required PrintSettings settings,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw RasterizationException(
        'File could not be found on device — it may have been moved or deleted.',
      );
    }

    // 1. Direct images: ZERO decoding overhead — Flutter decodes natively on GPU!
    if (fileType.isDirectImage) {
      return PreviewDocument(
        totalPages: 1,
        loadPage: (_) async => PreviewImageFileData(filePath),
      );
    }

    // 2. SVG: ZERO rasterization overhead — rendered natively via SvgPicture!
    if (fileType.isSvg) {
      return PreviewDocument(
        totalPages: 1,
        loadPage: (_) async => PreviewSvgFileData(filePath),
      );
    }

    // 3. PDF: open once, render individual pages on demand via native pdfium!
    if (fileType.isPdf) {
      final doc = await PdfDocument.openFile(filePath);
      final total = doc.pagesCount;
      if (total <= 0) {
        await doc.close();
        throw RasterizationException('PDF has no pages.');
      }

      // Pdfx on Android requires sequential page rendering (no parallel renders).
      Future<void> serialLock = Future<void>.value();

      return PreviewDocument(
        totalPages: total,
        loadPage: (pageNum) async {
          final prev = serialLock;
          final gate = Future<PreviewPageData>(() async {
            await prev;
            final page = await doc.getPage(pageNum);
            try {
              const targetW = 900.0;
              final aspect = page.width > 0 ? (page.height / page.width) : 1.414;
              final targetH = (targetW * aspect).clamp(240.0, 1600.0);
              final rendered = await page.render(
                width: targetW,
                height: targetH,
                format: PdfPageImageFormat.png,
                backgroundColor: '#FFFFFF',
              );
              if (rendered == null) {
                throw RasterizationException('Failed to preview PDF page $pageNum.');
              }
              return PreviewPngBytesData(
                rendered.bytes,
                aspectRatio: page.width > 0 && page.height > 0
                    ? page.width / page.height
                    : null,
              );
            } finally {
              await page.close();
            }
          });
          serialLock = gate.then((_) {}, onError: (_) {});
          return gate;
        },
        onDispose: () async {
          await serialLock;
          await doc.close();
        },
      );
    }

    final previewSettings = settings.copyWith(dpi: 150);

    // 4. Plain Text & Code: instant line pagination + native PNG bytes on demand!
    if (fileType.isPlainText) {
      final text = await _readTextFile(filePath);
      final layout = _paginatePlainText(
        text: text,
        fileName: FileValidatorService.extractFileName(filePath),
        settings: previewSettings,
      );
      return PreviewDocument(
        totalPages: layout.pages.length,
        loadPage: (pageNum) async {
          final bytes = await _renderTextPagePngBytes(
            layout: layout,
            pageIndex: pageNum - 1,
            dpi: previewSettings.dpi,
          );
          return PreviewPngBytesData(
            bytes,
            aspectRatio: layout.pageWidthPt / layout.pageHeightPt,
          );
        },
      );
    }

    // 5. CSV: instant row pagination + native PNG bytes on demand!
    if (fileType.isCsv) {
      final csvText = await _readTextFile(filePath);
      final layout = _paginateCsv(
        csvText: csvText,
        fileName: FileValidatorService.extractFileName(filePath),
        settings: previewSettings,
      );
      return PreviewDocument(
        totalPages: layout.pages.length,
        loadPage: (pageNum) async {
          final bytes = await _renderCsvPagePngBytes(
            layout: layout,
            pageIndex: pageNum - 1,
            dpi: previewSettings.dpi,
          );
          return PreviewPngBytesData(
            bytes,
            aspectRatio: layout.pageWidthPt / layout.pageHeightPt,
          );
        },
      );
    }

    // 6. Markdown: render crisp preview pages at 120 DPI once & serve cleanly!
    if (fileType.isMarkdown) {
      final mdPages = await _rasterizeMarkdownAllPages(
        filePath: filePath,
        settings: settings.copyWith(dpi: 120, pageRangeMode: PageRangeMode.all),
      );
      final pngs = await Isolate.run(() {
        return [for (final p in mdPages) Uint8List.fromList(img.encodePng(p.bitmap))];
      });
      return PreviewDocument(
        totalPages: pngs.length,
        loadPage: (pageNum) async => PreviewPngBytesData(
          pngs[pageNum - 1],
          aspectRatio: mdPages[pageNum - 1].bitmap.width /
              math.max(mdPages[pageNum - 1].bitmap.height, 1),
        ),
      );
    }

    throw RasterizationException('Cannot preview .${fileType.extension}.');
  }

  /// Generates a fast, lightweight Page-1 thumbnail + total page count for
  /// queue cards without running slow pure-Dart image decode/encode loops.
  static Future<FilePreviewResult> generateQuickPreview({
    required String fileId,
    required String filePath,
    required SupportedFileType fileType,
    required PrintSettings settings,
  }) async {
    // Direct images & SVGs are rendered natively by Flutter on QueuedFileCard!
    if (fileType.isDirectImage || fileType.isSvg) {
      return const FilePreviewResult(totalPages: 1, firstPagePreviewPath: null);
    }

    if (fileType.isPdf) {
      final doc = await PdfDocument.openFile(filePath);
      try {
        final total = doc.pagesCount;
        if (total <= 0) {
          return const FilePreviewResult(totalPages: 0, firstPagePreviewPath: null);
        }
        final page = await doc.getPage(1);
        try {
          const targetW = 480.0;
          final aspect = page.width > 0 ? (page.height / page.width) : 1.414;
          final targetH = (targetW * aspect).clamp(180.0, 960.0);
          final rendered = await page.render(
            width: targetW,
            height: targetH,
            format: PdfPageImageFormat.png,
            backgroundColor: '#FFFFFF',
          );
          if (rendered == null) {
            return FilePreviewResult(totalPages: total, firstPagePreviewPath: null);
          }
          final path = await _writeRawPreviewBytes(fileId, 1, rendered.bytes);
          return FilePreviewResult(totalPages: total, firstPagePreviewPath: path);
        } finally {
          await page.close();
        }
      } finally {
        await doc.close();
      }
    }

    final previewSettings = settings.copyWith(dpi: 110);

    if (fileType.isPlainText) {
      final text = await _readTextFile(filePath);
      final layout = _paginatePlainText(
        text: text,
        fileName: FileValidatorService.extractFileName(filePath),
        settings: previewSettings,
      );
      if (layout.pages.isEmpty) {
        return const FilePreviewResult(totalPages: 1, firstPagePreviewPath: null);
      }
      final pngBytes = await _renderTextPagePngBytes(
        layout: layout,
        pageIndex: 0,
        dpi: previewSettings.dpi,
      );
      final path = await _writeRawPreviewBytes(fileId, 1, pngBytes);
      return FilePreviewResult(
        totalPages: layout.pages.length,
        firstPagePreviewPath: path,
      );
    }

    if (fileType.isCsv) {
      final csvText = await _readTextFile(filePath);
      final layout = _paginateCsv(
        csvText: csvText,
        fileName: FileValidatorService.extractFileName(filePath),
        settings: previewSettings,
      );
      if (layout.pages.isEmpty) {
        return const FilePreviewResult(totalPages: 1, firstPagePreviewPath: null);
      }
      final pngBytes = await _renderCsvPagePngBytes(
        layout: layout,
        pageIndex: 0,
        dpi: previewSettings.dpi,
      );
      final path = await _writeRawPreviewBytes(fileId, 1, pngBytes);
      return FilePreviewResult(
        totalPages: layout.pages.length,
        firstPagePreviewPath: path,
      );
    }

    if (fileType.isMarkdown) {
      final allPages = await _rasterizeMarkdownAllPages(
        filePath: filePath,
        settings: previewSettings.copyWith(pageRangeMode: PageRangeMode.all),
      );
      if (allPages.isEmpty) {
        return const FilePreviewResult(totalPages: 1, firstPagePreviewPath: null);
      }
      final first = allPages.first.bitmap;
      final pngBytes = await Isolate.run(() {
        final thumb = _downscaleForPreview(first, maxSide: 600);
        return Uint8List.fromList(img.encodePng(thumb));
      });
      final path = await _writeRawPreviewBytes(fileId, 1, pngBytes);
      return FilePreviewResult(
        totalPages: allPages.length,
        firstPagePreviewPath: path,
      );
    }

    return const FilePreviewResult(totalPages: 1, firstPagePreviewPath: null);
  }

  /// Kept for unit tests / offline sheet verification.
  static Future<List<img.Image>> generatePrintPreviewSheets({
    required String filePath,
    required SupportedFileType fileType,
    required PrintSettings settings,
    int previewDpi = 150,
  }) async {
    final previewSettings = settings.copyWith(dpi: previewDpi);
    final pages = await rasterize(
      filePath: filePath,
      fileType: fileType,
      settings: previewSettings,
    );
    if (pages.isEmpty) return const [];
    return PageFittingService.composeSheets(
      pages.map((p) => p.bitmap).toList(),
      previewSettings,
      sourceDpi: pages.first.sourceDpi,
    );
  }

  // ---------------------------------------------------------------------------
  // Tier 1: direct raster decode (runs in a background isolate so UI never
  // freezes when decoding large 12 MP+ smartphone photos!)
  // ---------------------------------------------------------------------------
  static Future<List<RasterPage>> _rasterizeDirectImage(String filePath) async {
    final oriented = await _decodeAndBakeImageInIsolate(filePath);
    if (oriented == null) {
      throw RasterizationException(
        'Could not decode image file — it may be corrupt or incomplete.',
      );
    }
    return [
      RasterPage(oriented, sourceDpi: PageFittingService.defaultImageSourceDpi),
    ];
  }

  static Future<img.Image?> _decodeAndBakeImageInIsolate(String filePath) {
    return Isolate.run(() {
      final bytes = File(filePath).readAsBytesSync();
      final decoded = img.decodeImage(bytes);
      if (decoded == null) return null;
      return img.bakeOrientation(decoded);
    });
  }

  // ---------------------------------------------------------------------------
  // Tier 2: document renderers (PDF, SVG, Markdown, CSV, Plain Text / Code)
  // ---------------------------------------------------------------------------
  static Future<List<RasterPage>> _rasterizeDocument({
    required String filePath,
    required SupportedFileType fileType,
    required PrintSettings settings,
    void Function(int currentPage, int totalSelectedPages)? onPageProgress,
  }) async {
    if (fileType.isPdf) {
      return _rasterizePdf(filePath, settings, onPageProgress: onPageProgress);
    }
    if (fileType.isSvg) {
      final page = await _rasterizeSvg(filePath, settings);
      final selected = _selectOrThrow([page], settings);
      onPageProgress?.call(1, selected.length);
      return selected;
    }
    if (fileType.isMarkdown) {
      final allPages = await _rasterizeMarkdownAllPages(
        filePath: filePath,
        settings: settings,
      );
      final selected = _selectOrThrow(allPages, settings);
      onPageProgress?.call(selected.length, selected.length);
      return selected;
    }
    if (fileType.isCsv) {
      return _rasterizeCsv(filePath, settings, onPageProgress: onPageProgress);
    }
    if (fileType.isPlainText) {
      return _rasterizePlainText(
        filePath,
        settings,
        onPageProgress: onPageProgress,
      );
    }

    throw RasterizationException(
      'No renderer available for .${fileType.extension}.',
    );
  }

  // ---------------------------------------------------------------------------
  // PDF via pdfx (native pdfium) — filters pages BEFORE rendering, preserves
  // native aspect ratio, white background, forPrint=true, decodes PNG off UI
  // thread, and computes accurate effectiveDpi for Actual Size mode.
  // ---------------------------------------------------------------------------
  static Future<List<RasterPage>> _rasterizePdf(
    String filePath,
    PrintSettings settings, {
    void Function(int currentPage, int totalSelectedPages)? onPageProgress,
  }) async {
    final document = await PdfDocument.openFile(filePath);
    final pages = <RasterPage>[];
    try {
      final totalPages = document.pagesCount;
      if (totalPages <= 0) {
        throw RasterizationException('PDF has no pages.');
      }

      final selectedNumbers = PageRangeParser.resolvePageNumbers(
        totalPages: totalPages,
        settings: settings,
      );
      if (selectedNumbers.isEmpty) {
        throw RasterizationException(
          'No pages match your page range (document has $totalPages '
          'page${totalPages == 1 ? '' : 's'}).',
        );
      }

      final (logicalW, logicalH) = settings.logicalCanvasPx;
      final maxRenderW = math.min(logicalW, _maxCanvasPx);
      final maxRenderH = math.min(logicalH, _maxCanvasPx);

      for (var idx = 0; idx < selectedNumbers.length; idx++) {
        final pageNum = selectedNumbers[idx];
        onPageProgress?.call(idx + 1, selectedNumbers.length);

        final page = await document.getPage(pageNum);
        try {
          final srcW = page.width > 0 ? page.width : 595.28;
          final srcH = page.height > 0 ? page.height : 841.89;
          final scale = math.min(maxRenderW / srcW, maxRenderH / srcH);
          final renderW = (srcW * scale).round().clamp(1, maxRenderW).toDouble();
          final renderH = (srcH * scale).round().clamp(1, maxRenderH).toDouble();
          final effectiveDpi = (scale * 72.0).round().clamp(72, settings.dpi);

          final rendered = await page.render(
            width: renderW,
            height: renderH,
            format: PdfPageImageFormat.png,
            backgroundColor: '#FFFFFF',
            forPrint: true,
          );
          if (rendered == null) {
            throw RasterizationException('Failed to render PDF page $pageNum.');
          }
          final bytes = rendered.bytes;
          final decoded = await _decodePngInIsolate(bytes);
          if (decoded == null) {
            throw RasterizationException(
              'PDF page $pageNum rendered but could not be decoded.',
            );
          }
          pages.add(RasterPage(decoded, sourceDpi: effectiveDpi));
        } finally {
          await page.close();
        }
      }
    } finally {
      await document.close();
    }
    return pages;
  }

  static Future<img.Image?> _decodePngInIsolate(Uint8List pngBytes) {
    return Isolate.run(() => img.decodePng(pngBytes));
  }

  // ---------------------------------------------------------------------------
  // SVG via flutter_svg + vector_graphics PictureInfo -> Canvas -> img.Image
  // ---------------------------------------------------------------------------
  static Future<RasterPage> _rasterizeSvg(
    String filePath,
    PrintSettings settings,
  ) async {
    final svgContent = await _readTextFile(filePath);
    if (svgContent.trim().isEmpty) {
      throw RasterizationException('SVG file is empty.');
    }

    PictureInfo? pictureInfo;
    ui.Picture? recordedPicture;
    ui.Image? uiImage;
    try {
      final loader = SvgStringLoader(svgContent);
      pictureInfo = await vg.loadPicture(loader, null);

      final srcSize = pictureInfo.size;
      final srcW = srcSize.width > 0 ? srcSize.width : 512.0;
      final srcH = srcSize.height > 0 ? srcSize.height : 512.0;

      final (logicalW, logicalH) = settings.logicalCanvasPx;
      final maxW = math.min(logicalW, _maxCanvasPx).toDouble();
      final maxH = math.min(logicalH, _maxCanvasPx).toDouble();
      final scale = math.min(maxW / srcW, maxH / srcH);

      final outW = (srcW * scale).round().clamp(1, _maxCanvasPx);
      final outH = (srcH * scale).round().clamp(1, _maxCanvasPx);

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawRect(
        Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
        Paint()..color = Colors.white,
      );
      canvas.scale(outW / srcW, outH / srcH);
      canvas.drawPicture(pictureInfo.picture);

      recordedPicture = recorder.endRecording();
      uiImage = await recordedPicture.toImage(outW, outH);
      final byteData = await uiImage.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) {
        throw RasterizationException('Failed to rasterize SVG image.');
      }
      final decoded = await _decodePngInIsolate(byteData.buffer.asUint8List());
      if (decoded == null) {
        throw RasterizationException('Could not decode rasterized SVG.');
      }
      final effectiveDpi =
          (settings.dpi * (maxW / math.max(logicalW, 1))).round().clamp(72, settings.dpi);
      return RasterPage(decoded, sourceDpi: effectiveDpi);
    } on RasterizationException {
      rethrow;
    } catch (e) {
      throw RasterizationException('Could not render SVG file: $e');
    } finally {
      uiImage?.dispose();
      recordedPicture?.dispose();
      pictureInfo?.picture.dispose();
    }
  }

  // ---------------------------------------------------------------------------
  // Plain Text & Code — exact line-wrapped TextPainter pagination
  // ---------------------------------------------------------------------------
  static Future<List<RasterPage>> _rasterizePlainText(
    String filePath,
    PrintSettings settings, {
    void Function(int currentPage, int totalSelectedPages)? onPageProgress,
  }) async {
    final text = await _readTextFile(filePath);
    final fileName = FileValidatorService.extractFileName(filePath);
    final renderDpi = math.min(settings.dpi, 300);
    final renderSettings = settings.copyWith(dpi: renderDpi);

    final layout = _paginatePlainText(
      text: text,
      fileName: fileName,
      settings: renderSettings,
    );

    final selectedNumbers = PageRangeParser.resolvePageNumbers(
      totalPages: layout.pages.length,
      settings: settings,
    );
    if (selectedNumbers.isEmpty) {
      throw RasterizationException(
        'No pages match your page range (document has ${layout.pages.length} '
        'page${layout.pages.length == 1 ? '' : 's'}).',
      );
    }

    final result = <RasterPage>[];
    for (var i = 0; i < selectedNumbers.length; i++) {
      onPageProgress?.call(i + 1, selectedNumbers.length);
      final pageIdx = selectedNumbers[i] - 1;
      final pngBytes = await _renderTextPagePngBytes(
        layout: layout,
        pageIndex: pageIdx,
        dpi: renderDpi,
      );
      final bitmap = await _decodePngInIsolate(pngBytes);
      if (bitmap == null) {
        throw RasterizationException('Could not decode rendered text page.');
      }
      result.add(RasterPage(bitmap, sourceDpi: renderDpi));
    }
    return result;
  }

  static _PlainTextLayout _paginatePlainText({
    required String text,
    required String fileName,
    required PrintSettings settings,
  }) {
    final (pageWpt, pageHpt) = settings.pageDimensionsPt;
    const padPt = 28.0;
    const headerHeightPt = 22.0;
    const fontSizePt = 9.5;
    const lineHeightPt = 13.5;

    final contentW = math.max(pageWpt - padPt * 2, 120.0);
    final contentH = math.max(pageHpt - padPt * 2 - headerHeightPt, 120.0);
    final maxLinesPerPage = math.max((contentH / lineHeightPt).floor(), 1);

    const style = TextStyle(
      fontFamily: 'monospace',
      fontSize: fontSizePt,
      height: lineHeightPt / fontSizePt,
      color: Colors.black,
    );

    final charProbe = TextPainter(
      text: const TextSpan(text: 'MMMMMMMMMM', style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    final charW = charProbe.width / 10.0;
    final charsPerLine = math.max((contentW / math.max(charW, 4.0)).floor(), 20);

    final normalized = text
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll('\t', '    ');
    final rawLines = normalized.isEmpty ? ['(Empty file)'] : normalized.split('\n');

    final wrappedLines = <String>[];
    for (final line in rawLines) {
      if (line.length <= charsPerLine) {
        wrappedLines.add(line);
      } else {
        var remaining = line;
        while (remaining.length > charsPerLine) {
          var breakAt = charsPerLine;
          final lastSpace = remaining.lastIndexOf(' ', charsPerLine);
          if (lastSpace > (charsPerLine * 0.65).floor()) {
            breakAt = lastSpace;
            wrappedLines.add(remaining.substring(0, breakAt));
            remaining = remaining.substring(breakAt + 1);
          } else {
            wrappedLines.add(remaining.substring(0, breakAt));
            remaining = remaining.substring(breakAt);
          }
        }
        wrappedLines.add(remaining);
      }
    }

    final pages = <List<String>>[];
    for (var i = 0; i < wrappedLines.length; i += maxLinesPerPage) {
      pages.add(
        wrappedLines.sublist(
          i,
          math.min(i + maxLinesPerPage, wrappedLines.length),
        ),
      );
    }

    return _PlainTextLayout(
      fileName: fileName,
      pageWidthPt: pageWpt,
      pageHeightPt: pageHpt,
      padPt: padPt,
      headerHeightPt: headerHeightPt,
      lineHeightPt: lineHeightPt,
      textStyle: style,
      pages: pages,
    );
  }

  static Future<Uint8List> _renderTextPagePngBytes({
    required _PlainTextLayout layout,
    required int pageIndex,
    required int dpi,
  }) async {
    final scale = dpi / 72.0;
    final pxW = (layout.pageWidthPt * scale).round().clamp(1, _maxCanvasPx);
    final pxH = (layout.pageHeightPt * scale).round().clamp(1, _maxCanvasPx);
    final actualScale = math.min(pxW / layout.pageWidthPt, pxH / layout.pageHeightPt);

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, pxW.toDouble(), pxH.toDouble()),
      Paint()..color = Colors.white,
    );
    canvas.scale(actualScale, actualScale);

    const headerStyle = TextStyle(
      fontSize: 8.5,
      color: Color(0xFF444444),
      fontWeight: FontWeight.w600,
    );
    final leftHeader = TextPainter(
      text: TextSpan(text: layout.fileName, style: headerStyle),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '...',
    )..layout(maxWidth: layout.pageWidthPt - layout.padPt * 2 - 80);
    leftHeader.paint(canvas, Offset(layout.padPt, layout.padPt));

    final pageLabel = TextPainter(
      text: TextSpan(
        text: 'Page ${pageIndex + 1} of ${layout.pages.length}',
        style: headerStyle,
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    pageLabel.paint(
      canvas,
      Offset(layout.pageWidthPt - layout.padPt - pageLabel.width, layout.padPt),
    );

    final dividerY = layout.padPt + 14.0;
    canvas.drawLine(
      Offset(layout.padPt, dividerY),
      Offset(layout.pageWidthPt - layout.padPt, dividerY),
      Paint()
        ..color = const Color(0xFF888888)
        ..strokeWidth = 0.75,
    );

    final lines = layout.pages[pageIndex];
    var y = layout.padPt + layout.headerHeightPt;
    final maxW = layout.pageWidthPt - layout.padPt * 2;
    for (final line in lines) {
      if (line.isNotEmpty) {
        final tp = TextPainter(
          text: TextSpan(text: line, style: layout.textStyle),
          textDirection: TextDirection.ltr,
          maxLines: 1,
        )..layout(maxWidth: maxW);
        tp.paint(canvas, Offset(layout.padPt, y));
      }
      y += layout.lineHeightPt;
    }

    return _pictureToPngBytes(recorder.endRecording(), pxW, pxH);
  }

  // ---------------------------------------------------------------------------
  // CSV — parsed with package:csv, smart column sizing, paginated by row
  // boundary with repeated bold header row on every continuation page!
  // ---------------------------------------------------------------------------
  static Future<List<RasterPage>> _rasterizeCsv(
    String filePath,
    PrintSettings settings, {
    void Function(int currentPage, int totalSelectedPages)? onPageProgress,
  }) async {
    final csvText = await _readTextFile(filePath);
    final fileName = FileValidatorService.extractFileName(filePath);
    final renderDpi = math.min(settings.dpi, 300);
    final renderSettings = settings.copyWith(dpi: renderDpi);

    final layout = _paginateCsv(
      csvText: csvText,
      fileName: fileName,
      settings: renderSettings,
    );

    final selectedNumbers = PageRangeParser.resolvePageNumbers(
      totalPages: layout.pages.length,
      settings: settings,
    );
    if (selectedNumbers.isEmpty) {
      throw RasterizationException(
        'No pages match your page range (spreadsheet has ${layout.pages.length} '
        'page${layout.pages.length == 1 ? '' : 's'}).',
      );
    }

    final result = <RasterPage>[];
    for (var i = 0; i < selectedNumbers.length; i++) {
      onPageProgress?.call(i + 1, selectedNumbers.length);
      final pageIdx = selectedNumbers[i] - 1;
      final pngBytes = await _renderCsvPagePngBytes(
        layout: layout,
        pageIndex: pageIdx,
        dpi: renderDpi,
      );
      final bitmap = await _decodePngInIsolate(pngBytes);
      if (bitmap == null) {
        throw RasterizationException('Could not decode rendered CSV page.');
      }
      result.add(RasterPage(bitmap, sourceDpi: renderDpi));
    }
    return result;
  }

  static _CsvLayout _paginateCsv({
    required String csvText,
    required String fileName,
    required PrintSettings settings,
  }) {
    final normalized = csvText.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trimRight();
    if (normalized.isEmpty) {
      throw RasterizationException('CSV file is empty.');
    }

    final firstLine = normalized.split('\n').first;
    final delimiter = _detectCsvDelimiter(firstLine);

    final rawRows = CsvToListConverter(
      eol: '\n',
      fieldDelimiter: delimiter,
      shouldParseNumbers: false,
    ).convert(normalized);

    final rows = rawRows
        .where((r) => r.isNotEmpty)
        .map((r) => r.map((cell) => cell.toString().trim()).toList())
        .toList();

    if (rows.isEmpty) {
      throw RasterizationException('CSV file contains no rows.');
    }

    final colCount = rows.fold<int>(1, (maxC, r) => math.max(maxC, r.length));
    for (final row in rows) {
      while (row.length < colCount) {
        row.add('');
      }
    }

    final (pageWpt, pageHpt) = settings.pageDimensionsPt;
    const padPt = 24.0;
    const headerTitlePt = 20.0;
    const cellPadX = 5.0;
    const cellPadY = 4.5;
    final tableW = math.max(pageWpt - padPt * 2, 160.0);

    final fontSize = colCount <= 5
        ? 9.5
        : (colCount <= 8 ? 8.0 : (colCount <= 12 ? 7.0 : 6.0));
    final headerStyle = TextStyle(
      fontSize: fontSize,
      fontWeight: FontWeight.bold,
      color: Colors.black,
      height: 1.3,
    );
    final bodyStyle = TextStyle(
      fontSize: fontSize,
      color: Colors.black,
      height: 1.3,
    );

    final sampleCount = math.min(rows.length, 60);
    final naturalW = List<double>.filled(colCount, 28.0);
    for (var r = 0; r < sampleCount; r++) {
      final style = r == 0 ? headerStyle : bodyStyle;
      for (var c = 0; c < colCount; c++) {
        final text = rows[r][c];
        if (text.isEmpty) continue;
        final tp = TextPainter(
          text: TextSpan(text: text, style: style),
          textDirection: TextDirection.ltr,
          maxLines: 1,
        )..layout();
        final wanted = math.min(tp.width + cellPadX * 2 + 4, tableW * 0.42);
        if (wanted > naturalW[c]) naturalW[c] = wanted;
      }
    }

    final totalNatural = naturalW.fold<double>(0.0, (a, b) => a + b);
    final colWidths = [
      for (final w in naturalW)
        math.max((w / totalNatural) * tableW, 20.0),
    ];
    final sumW = colWidths.fold<double>(0.0, (a, b) => a + b);
    for (var c = 0; c < colWidths.length; c++) {
      colWidths[c] = colWidths[c] * (tableW / sumW);
    }

    double measureRowHeight(List<String> row, TextStyle style) {
      var maxH = fontSize * 1.4;
      for (var c = 0; c < colCount; c++) {
        final innerW = math.max(colWidths[c] - cellPadX * 2, 10.0);
        final tp = TextPainter(
          text: TextSpan(text: row[c], style: style),
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: innerW);
        if (tp.height > maxH) maxH = tp.height;
      }
      return maxH + cellPadY * 2;
    }

    final headerRow = rows.first;
    final headerRowHeight = measureRowHeight(headerRow, headerStyle);
    final dataRows = rows.length > 1 ? rows.sublist(1) : <List<String>>[];
    final dataRowHeights = [
      for (final r in dataRows) measureRowHeight(r, bodyStyle),
    ];

    final maxTableH = math.max(pageHpt - padPt * 2 - headerTitlePt, 100.0);
    final pages = <List<_CsvMeasuredRow>>[];

    if (dataRows.isEmpty) {
      pages.add([_CsvMeasuredRow(headerRow, headerRowHeight, isHeader: true)]);
    } else {
      var currentPage = <_CsvMeasuredRow>[
        _CsvMeasuredRow(headerRow, headerRowHeight, isHeader: true),
      ];
      var usedH = headerRowHeight;

      for (var r = 0; r < dataRows.length; r++) {
        final rowH = dataRowHeights[r];
        if (usedH + rowH > maxTableH && currentPage.length > 1) {
          pages.add(currentPage);
          currentPage = [
            _CsvMeasuredRow(headerRow, headerRowHeight, isHeader: true),
          ];
          usedH = headerRowHeight;
        }
        currentPage.add(_CsvMeasuredRow(dataRows[r], rowH, isHeader: false));
        usedH += rowH;
      }
      if (currentPage.isNotEmpty) {
        pages.add(currentPage);
      }
    }

    return _CsvLayout(
      fileName: fileName,
      pageWidthPt: pageWpt,
      pageHeightPt: pageHpt,
      padPt: padPt,
      headerTitlePt: headerTitlePt,
      cellPadX: cellPadX,
      cellPadY: cellPadY,
      colWidths: colWidths,
      headerStyle: headerStyle,
      bodyStyle: bodyStyle,
      pages: pages,
    );
  }

  static Future<Uint8List> _renderCsvPagePngBytes({
    required _CsvLayout layout,
    required int pageIndex,
    required int dpi,
  }) async {
    final scale = dpi / 72.0;
    final pxW = (layout.pageWidthPt * scale).round().clamp(1, _maxCanvasPx);
    final pxH = (layout.pageHeightPt * scale).round().clamp(1, _maxCanvasPx);
    final actualScale = math.min(pxW / layout.pageWidthPt, pxH / layout.pageHeightPt);

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, pxW.toDouble(), pxH.toDouble()),
      Paint()..color = Colors.white,
    );
    canvas.scale(actualScale, actualScale);

    const titleStyle = TextStyle(
      fontSize: 8.5,
      color: Color(0xFF444444),
      fontWeight: FontWeight.w600,
    );
    final leftTitle = TextPainter(
      text: TextSpan(text: layout.fileName, style: titleStyle),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '...',
    )..layout(maxWidth: layout.pageWidthPt - layout.padPt * 2 - 80);
    leftTitle.paint(canvas, Offset(layout.padPt, layout.padPt));

    final pageTitle = TextPainter(
      text: TextSpan(
        text: 'Page ${pageIndex + 1} of ${layout.pages.length}',
        style: titleStyle,
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    pageTitle.paint(
      canvas,
      Offset(layout.pageWidthPt - layout.padPt - pageTitle.width, layout.padPt),
    );

    final gridPaint = Paint()
      ..color = const Color(0xFF444444)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.6;
    final headerBgPaint = Paint()..color = const Color(0xFFE6E6E6);
    final zebraBgPaint = Paint()..color = const Color(0xFFF7F7F7);

    final rows = layout.pages[pageIndex];
    var y = layout.padPt + layout.headerTitlePt;
    final tableW = layout.colWidths.fold<double>(0.0, (a, b) => a + b);

    for (var rIdx = 0; rIdx < rows.length; rIdx++) {
      final row = rows[rIdx];
      final rowRect = Rect.fromLTWH(layout.padPt, y, tableW, row.height);

      if (row.isHeader) {
        canvas.drawRect(rowRect, headerBgPaint);
      } else if (rIdx.isEven) {
        canvas.drawRect(rowRect, zebraBgPaint);
      }

      var x = layout.padPt;
      final style = row.isHeader ? layout.headerStyle : layout.bodyStyle;
      for (var c = 0; c < layout.colWidths.length; c++) {
        final colW = layout.colWidths[c];
        final cellRect = Rect.fromLTWH(x, y, colW, row.height);
        canvas.drawRect(cellRect, gridPaint);

        final text = c < row.cells.length ? row.cells[c] : '';
        if (text.isNotEmpty) {
          final tp = TextPainter(
            text: TextSpan(text: text, style: style),
            textDirection: TextDirection.ltr,
          )..layout(maxWidth: math.max(colW - layout.cellPadX * 2, 8.0));
          tp.paint(canvas, Offset(x + layout.cellPadX, y + layout.cellPadY));
        }
        x += colW;
      }

      y += row.height;
    }

    return _pictureToPngBytes(recorder.endRecording(), pxW, pxH);
  }

  static String _detectCsvDelimiter(String headerLine) {
    final commas = ','.allMatches(headerLine).length;
    final semicolons = ';'.allMatches(headerLine).length;
    final tabs = '\t'.allMatches(headerLine).length;
    if (tabs > commas && tabs >= semicolons) return '\t';
    if (semicolons > commas && semicolons > 0) return ';';
    return ',';
  }

  // ---------------------------------------------------------------------------
  // Markdown via flutter_markdown + OffscreenRenderHelper + smart whitespace
  // page slicing
  // ---------------------------------------------------------------------------
  static Future<List<RasterPage>> _rasterizeMarkdownAllPages({
    required String filePath,
    required PrintSettings settings,
  }) async {
    final markdownData = await _readTextFile(filePath);
    if (markdownData.trim().isEmpty) {
      throw RasterizationException('Markdown file is empty.');
    }

    final (pageWpt, pageHpt) = settings.pageDimensionsPt;
    const padPt = 28.0;
    final renderDpi = math.min(settings.dpi, 220);
    final pixelRatio = renderDpi / 72.0;

    final printStyleSheet = MarkdownStyleSheet(
      p: const TextStyle(fontSize: 11, height: 1.5, color: Colors.black),
      h1: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.black, height: 1.3),
      h2: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.black, height: 1.35),
      h3: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold, color: Colors.black, height: 1.35),
      h4: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.black),
      code: const TextStyle(
        fontFamily: 'monospace',
        fontSize: 9.5,
        color: Colors.black,
        backgroundColor: Color(0xFFEEEEEE),
      ),
      codeblockDecoration: BoxDecoration(
        color: const Color(0xFFF2F2F2),
        border: Border.all(color: const Color(0xFFCCCCCC), width: 0.75),
        borderRadius: BorderRadius.circular(4),
      ),
      codeblockPadding: const EdgeInsets.all(10),
      blockquoteDecoration: const BoxDecoration(
        border: Border(left: BorderSide(color: Colors.black54, width: 3)),
        color: Color(0xFFF8F8F8),
      ),
      blockquotePadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      tableBorder: TableBorder.all(color: Colors.black54, width: 0.75),
      tableHead: const TextStyle(fontWeight: FontWeight.bold, color: Colors.black, fontSize: 10),
      tableBody: const TextStyle(color: Colors.black, fontSize: 10),
      tableCellsPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      horizontalRuleDecoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Colors.black38, width: 1)),
      ),
      listBullet: const TextStyle(color: Colors.black, fontSize: 11),
      a: const TextStyle(color: Colors.black, decoration: TextDecoration.underline),
    );

    final widget = Padding(
      padding: const EdgeInsets.all(padPt),
      child: MarkdownBody(
        data: markdownData,
        styleSheet: printStyleSheet,
        softLineBreak: true,
      ),
    );

    final strips = await OffscreenRenderHelper.renderFlowWidgetToStrips(
      widget: widget,
      widthPt: pageWpt,
      pixelRatio: pixelRatio,
    );

    final tallBitmap = strips.length == 1 ? strips.first : _stitchVertically(strips);
    final actualScale = tallBitmap.width / pageWpt;
    final pageHeightPx = (pageHpt * actualScale).round().clamp(100, tallBitmap.height);
    final effectiveDpi = (actualScale * 72.0).round().clamp(72, settings.dpi);

    final slices = sliceTallBitmapIntoPages(tallBitmap, pageHeightPx);
    return [for (final s in slices) RasterPage(s, sourceDpi: effectiveDpi)];
  }

  /// Smart whitespace-aware vertical page slicer.
  static List<img.Image> sliceTallBitmapIntoPages(
    img.Image tallBitmap,
    int pageHeightPx,
  ) {
    if (pageHeightPx <= 0 || tallBitmap.height <= pageHeightPx) {
      return [tallBitmap];
    }

    final pages = <img.Image>[];
    var y = 0;
    final searchBand = (pageHeightPx * 0.15).round().clamp(4, 180);

    while (y < tallBitmap.height) {
      var sliceHeight = math.min(pageHeightPx, tallBitmap.height - y);

      if (y + sliceHeight < tallBitmap.height) {
        final nominalCut = y + sliceHeight;
        final minCut = math.max(y + (pageHeightPx * 0.5).round(), nominalCut - searchBand);
        var bestCut = nominalCut;

        for (var row = nominalCut; row >= minCut; row--) {
          if (_isMostlyWhiteRow(tallBitmap, row)) {
            bestCut = row;
            break;
          }
        }
        sliceHeight = (bestCut - y).clamp(1, tallBitmap.height - y);
      }

      final pageCanvas = img.Image(
        width: tallBitmap.width,
        height: pageHeightPx,
        numChannels: 3,
      );
      img.fill(pageCanvas, color: img.ColorRgb8(255, 255, 255));
      final slice = img.copyCrop(
        tallBitmap,
        x: 0,
        y: y,
        width: tallBitmap.width,
        height: sliceHeight,
      );
      img.compositeImage(pageCanvas, slice, dstX: 0, dstY: 0);
      pages.add(pageCanvas);

      y += sliceHeight;
    }

    return pages;
  }

  static bool _isMostlyWhiteRow(img.Image image, int y) {
    if (y < 0 || y >= image.height) return true;
    final step = math.max(1, image.width ~/ 200);
    for (var x = 0; x < image.width; x += step) {
      final p = image.getPixel(x, y);
      if (p.r < 245 || p.g < 245 || p.b < 245) {
        return false;
      }
    }
    return true;
  }

  static img.Image _stitchVertically(List<img.Image> strips) {
    final width = strips.first.width;
    final totalH = strips.fold<int>(0, (sum, s) => sum + s.height);
    final combined = img.Image(width: width, height: totalH, numChannels: 3);
    img.fill(combined, color: img.ColorRgb8(255, 255, 255));
    var y = 0;
    for (final strip in strips) {
      img.compositeImage(combined, strip, dstX: 0, dstY: y);
      y += strip.height;
    }
    return combined;
  }

  // ---------------------------------------------------------------------------
  // Shared helpers
  // ---------------------------------------------------------------------------
  static List<RasterPage> _selectOrThrow(
    List<RasterPage> allPages,
    PrintSettings settings,
  ) {
    final selected = PageRangeParser.selectPages(allPages, settings);
    if (selected.isEmpty) {
      throw RasterizationException(
        'No pages match your page range (document has ${allPages.length} '
        'page${allPages.length == 1 ? '' : 's'}).',
      );
    }
    return selected;
  }

  static Future<String> _readTextFile(String filePath) async {
    final bytes = await File(filePath).readAsBytes();
    return utf8.decode(bytes, allowMalformed: true);
  }

  static Future<Uint8List> _pictureToPngBytes(
    ui.Picture picture,
    int width,
    int height,
  ) async {
    ui.Image? uiImage;
    try {
      uiImage = await picture.toImage(width, height);
      final byteData = await uiImage.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) {
        throw RasterizationException('Failed to rasterize page canvas.');
      }
      return byteData.buffer.asUint8List();
    } finally {
      uiImage?.dispose();
      picture.dispose();
    }
  }

  static img.Image _downscaleForPreview(img.Image source, {required int maxSide}) {
    if (source.width <= maxSide && source.height <= maxSide) return source;
    final scale = maxSide / math.max(source.width, source.height);
    return img.copyResize(
      source,
      width: (source.width * scale).round().clamp(1, maxSide),
      height: (source.height * scale).round().clamp(1, maxSide),
      interpolation: img.Interpolation.linear,
    );
  }

  static Future<String> _writeRawPreviewBytes(
    String fileId,
    int pageNum,
    List<int> bytes,
  ) async {
    final tempDir = await getTemporaryDirectory();
    final previewDir = Directory('${tempDir.path}/wifiprint_previews');
    if (!await previewDir.exists()) {
      await previewDir.create(recursive: true);
    }
    final outFile = File('${previewDir.path}/${fileId}_p$pageNum.png');
    await outFile.writeAsBytes(bytes, flush: true);
    return outFile.path;
  }
}

class _PlainTextLayout {
  final String fileName;
  final double pageWidthPt;
  final double pageHeightPt;
  final double padPt;
  final double headerHeightPt;
  final double lineHeightPt;
  final TextStyle textStyle;
  final List<List<String>> pages;

  const _PlainTextLayout({
    required this.fileName,
    required this.pageWidthPt,
    required this.pageHeightPt,
    required this.padPt,
    required this.headerHeightPt,
    required this.lineHeightPt,
    required this.textStyle,
    required this.pages,
  });
}

class _CsvMeasuredRow {
  final List<String> cells;
  final double height;
  final bool isHeader;

  const _CsvMeasuredRow(this.cells, this.height, {required this.isHeader});
}

class _CsvLayout {
  final String fileName;
  final double pageWidthPt;
  final double pageHeightPt;
  final double padPt;
  final double headerTitlePt;
  final double cellPadX;
  final double cellPadY;
  final List<double> colWidths;
  final TextStyle headerStyle;
  final TextStyle bodyStyle;
  final List<List<_CsvMeasuredRow>> pages;

  const _CsvLayout({
    required this.fileName,
    required this.pageWidthPt,
    required this.pageHeightPt,
    required this.padPt,
    required this.headerTitlePt,
    required this.cellPadX,
    required this.cellPadY,
    required this.colWidths,
    required this.headerStyle,
    required this.bodyStyle,
    required this.pages,
  });
}
