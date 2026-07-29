import 'dart:typed_data';
import 'package:image/image.dart' as img;

import '../models/print_settings.dart';

/// Encodes rendered page bitmaps into a PCL 5e byte stream for the
/// HP LaserJet 1320, sent raw over the JetDirect socket (port 9100).
///
/// Reference: HP PCL 5 Technical Reference Manual. Key escape sequences
/// used here:
///   Esc E                    - Printer reset
///   Esc &l<n>O                - Orientation (0=portrait, 1=landscape)
///   Esc &l<n>A                - Page size (2=letter, 26=A4, etc.)
///   Esc &l<n>S                - Simplex/duplex (0=simplex, 1=duplex long-edge)
///   Esc *t<n>R                - Raster resolution (dpi)
///   Esc *r1A                  - Start raster graphics
///   Esc *b<n>W ...            - Transfer raster data (n = byte count)
///   Esc *rB / Esc *rC         - End raster graphics
///   Esc &l<n>X                - Number of copies
///   Esc l L                   - Form feed / eject page
class PclEncoderService {
  static const int _esc = 0x1B;

  /// Builds the complete byte stream for one queued file's pages,
  /// respecting global PrintSettings (copies, duplex, page range, etc).
  /// Multiple files in a batch should each call this and concatenate the
  /// results (with a reset between files) — see PrinterSocketService.
  static Uint8List encodeDocument({
    required List<img.Image> pages,
    required PrintSettings settings,
  }) {
    final buffer = BytesBuilder();

    // --- Printer reset: always start clean ---
    buffer.add(_escSeq('E'));

    // --- Page setup, applies to all pages in this document ---
    buffer.add(_escSeq('&l${_orientationCode(settings)}O'));
    buffer.add(_escSeq('&l${_paperSizeCode(settings)}A'));
    buffer.add(_escSeq('&l${settings.duplex ? 1 : 0}S'));
    buffer.add(_escSeq('&l${settings.copies}X'));
    buffer.add(_escSeq('*t${settings.dpi}R'));

    final selectedPages = _applyPageRange(pages, settings);

    for (var i = 0; i < selectedPages.length; i++) {
      final page = selectedPages[i];
      buffer.add(_encodeRasterPage(page, settings));

      final isLastPage = i == selectedPages.length - 1;
      if (!isLastPage) {
        buffer.add(_escSeq('&l0H')); // form feed after each page (not last)
      }
    }

    // --- End of job ---
    buffer.add(_escSeq('*rC')); // end raster graphics, if still open
    buffer.add(_escSeq('E')); // reset printer state for next job

    return buffer.toBytes();
  }

  // ---------------------------------------------------------------------
  // Single-page raster encoding
  // ---------------------------------------------------------------------
  static Uint8List _encodeRasterPage(img.Image page, PrintSettings settings) {
    final buffer = BytesBuilder();

    // Convert to 1-bit monochrome for a laser printer by default.
    // AGENT TODO: expose a "grayscale/color" toggle in settings if the
    // 1320 model in use supports it — the base LaserJet 1320 is
    // monochrome-only, so 1-bit is correct for this specific printer.
    final mono = img.grayscale(page);

    buffer.add(_escSeq('*r1A')); // start raster graphics, default position

    if (settings.layout == PageLayout.landscape) {
      // LANDSCAPE FIX:
      //
      // In PCL, `Esc &l1O` (landscape orientation) rotates the logical
      // page 90° counter-clockwise. After this command:
      //   - Logical "top of page" = physical left edge
      //   - Logical "left of page" = physical bottom edge
      //   - Raster rows go from physical left → right (logical top → bottom)
      //   - Each raster row spans from physical bottom → top (logical left → right)
      //
      // The bitmap from PageFittingService is rendered at landscape pixel
      // dimensions (e.g., 7016×4961 for A4 landscape at 600dpi). If we
      // sent this bitmap row-by-row with `Esc &l1O`, the printer would
      // interpret 7016-pixel-wide rows as spanning the physical page
      // height (4961px) — which is wrong and causes the "landscape
      // doesn't work" bug.
      //
      // FIX: Transpose the raster data. For landscape mode, each PCL
      // "row" is one column of the bitmap (from top to bottom). This
      // matches the rotated logical coordinate system:
      //   - PCL row width = bitmap height (physical page height in px)
      //   - PCL row count = bitmap width (physical page width in px)
      _encodeLandscapeRaster(mono, buffer);
    } else {
      // Portrait: normal row-by-row encoding
      _encodePortraitRaster(mono, buffer);
    }

    buffer.add(_escSeq('*rB')); // end raster graphics for this page
    return buffer.toBytes();
  }

  /// Applies Floyd-Steinberg dithering to a grayscale image and returns
  /// a 1-bit (monochrome) image. This produces significantly better
  /// results for photos and gradients compared to simple thresholding.
  ///
  /// The algorithm diffuses the quantization error to neighboring pixels
  /// using the standard Floyd-Steinberg kernel:
  ///   [  0   0   0  ]   * 7/16 = right
  ///   [  0   0   X  ]   * 3/16 = bottom-left
  ///   [  0   3/16 5/16 1/16 ]   * 5/16 = bottom
  ///                               * 1/16 = bottom-right
  ///
  /// For performance, we use a single-row error buffer approach instead
  /// of a full 2D error array, processing left-to-right, top-to-bottom.
  static img.Image _ditherFloydSteinberg(img.Image gray) {
    final width = gray.width;
    final height = gray.height;
    final result = img.Image(width: width, height: height, numChannels: 1);

    // Error diffusion buffers: two rows of floating point errors.
    // We use two buffers and swap them each row to avoid allocating
    // a full-height 2D array.
    final errors1 = Float64List(width + 2);
    final errors2 = Float64List(width + 2);

    // Pointers to current and next error rows (ping-pong).
    // We'll swap these each time we move to the next row.
    var currentErrors = errors1;
    var nextErrors = errors2;

    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        // Get original pixel luminance (0-255) plus accumulated error
        final pixel = gray.getPixel(x, y);
        final oldLuminance = pixel.r.toDouble() + currentErrors[x + 1];

        // Clamp and threshold
        final clamped = oldLuminance.clamp(0.0, 255.0);
        final newLuminance = clamped < 128.0 ? 0.0 : 255.0;

        // Set the output pixel
        result.setPixelRgb(x, y, newLuminance.toInt(), newLuminance.toInt(), newLuminance.toInt());

        // Compute quantization error
        final error = clamped - newLuminance;

        // Distribute error to neighboring pixels (Floyd-Steinberg kernel)
        // right (x+1, y)     = current row, error * 7/16
        currentErrors[x + 2] += error * (7.0 / 16.0);
        // bottom-left (x-1, y+1) = next row, error * 3/16
        if (x > 0) {
          nextErrors[x] += error * (3.0 / 16.0);
        }
        // bottom (x, y+1)   = next row, error * 5/16
        nextErrors[x + 1] += error * (5.0 / 16.0);
        // bottom-right (x+1, y+1) = next row, error * 1/16
        nextErrors[x + 2] += error * (1.0 / 16.0);
      }

      // Swap error buffers for the next row
      // Clear nextErrors for the upcoming row (it becomes the new currentErrors)
      // But first, zero out the first element and set up for the next pass
      final temp = currentErrors;
      currentErrors = nextErrors;
      nextErrors = temp;
      // Clear the row we just swapped in (we'll write to it next pass)
      for (var i = 0; i < width + 2; i++) {
        nextErrors[i] = 0.0;
      }
    }

    return result;
  }

  /// Encodes raster data for portrait orientation.
  /// Rows are sent from top to bottom, each row spans left to right.
  /// Uses Floyd-Steinberg dithering instead of hard thresholding for
  /// superior image quality on photos and gradients.
  static void _encodePortraitRaster(img.Image mono, BytesBuilder buffer) {
    // Apply Floyd-Steinberg dithering for better quality
    final dithered = _ditherFloydSteinberg(mono);

    final rowBytes = (dithered.width + 7) ~/ 8;
    for (var y = 0; y < dithered.height; y++) {
      final rowData = Uint8List(rowBytes);
      for (var x = 0; x < dithered.width; x++) {
        final pixel = dithered.getPixel(x, y);
        final luminance = pixel.r; // grayscale -> r==g==b
        final isBlack = luminance < 128;
        if (isBlack) {
          rowData[x >> 3] |= (0x80 >> (x & 7));
        }
      }
      // Uncompressed raster transfer (mode 0). AGENT TODO: implement
      // PCL mode 2 (RLE) or mode 9 (delta row) compression for large
      // pages — uncompressed works but produces large payloads and
      // slower transfer for full-page 600dpi images.
      buffer.add(_escSeq('*b${rowData.length}W'));
      buffer.add(rowData);
    }
  }

  /// Encodes raster data for landscape orientation by transposing the
  /// bitmap: each PCL "row" is one column of the original bitmap.
  ///
  /// In PCL landscape mode, the logical coordinate system is rotated 90°
  /// CCW. The raster data must be sent in this rotated system:
  ///   - PCL row width = physical page height in pixels = bitmap height
  ///   - PCL row count = physical page width in pixels = bitmap width
  ///
  /// By iterating x (columns) in the outer loop and y (rows) in the
  /// inner loop, we produce transposed raster data that matches the
  /// rotated PCL coordinate system without needing to rotate the entire
  /// bitmap in memory.
  /// Uses Floyd-Steinberg dithering for superior image quality.
  static void _encodeLandscapeRaster(img.Image mono, BytesBuilder buffer) {
    // Apply Floyd-Steinberg dithering for better quality
    final dithered = _ditherFloydSteinberg(mono);

    // In landscape mode, the bitmap is wider than tall (e.g., 7016×4961).
    // Each PCL row spans the physical page height = bitmap height pixels.
    final rowBytes = (dithered.height + 7) ~/ 8;
    for (var x = 0; x < dithered.width; x++) {
      final rowData = Uint8List(rowBytes);
      for (var y = 0; y < dithered.height; y++) {
        final pixel = dithered.getPixel(x, y);
        final luminance = pixel.r; // grayscale -> r==g==b
        final isBlack = luminance < 128;
        if (isBlack) {
          rowData[y >> 3] |= (0x80 >> (y & 7));
        }
      }
      buffer.add(_escSeq('*b${rowData.length}W'));
      buffer.add(rowData);
    }
  }

  // ---------------------------------------------------------------------
  // Page range filtering (All / Odd / Even / Custom "1-5,8,11-13")
  // ---------------------------------------------------------------------
  static List<img.Image> _applyPageRange(
    List<img.Image> pages,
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
  // PCL constant lookups
  // ---------------------------------------------------------------------
  static int _orientationCode(PrintSettings settings) {
    return settings.layout == PageLayout.portrait ? 0 : 1;
  }

  static int _paperSizeCode(PrintSettings settings) {
    // PCL paper size codes (Esc &l<n>A):
    //   2  = Letter, 3 = Legal, 25 = A5, 26 = A4
    switch (settings.paperSize) {
      case PaperSize.letter:
        return 2;
      case PaperSize.legal:
        return 3;
      case PaperSize.a5:
        return 25;
      case PaperSize.a4:
        return 26;
    }
  }

  static Uint8List _escSeq(String command) {
    return Uint8List.fromList([_esc, ...command.codeUnits]);
  }
}