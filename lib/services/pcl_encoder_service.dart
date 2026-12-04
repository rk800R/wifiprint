import 'dart:typed_data';
import 'package:image/image.dart' as img;

import '../models/print_settings.dart';

/// Encodes fitted sheet bitmaps into an HP PCL 5e byte stream for the
/// HP LaserJet 1320 (raw JetDirect socket on port 9100).
///
/// Follows the exact Ghostscript `ljet4` / HP PCL 5e initialization order:
///   1. Esc E              - Printer reset
///   2. Esc &l<n>A         - Paper size FIRST (internally resets margins)
///   3. Esc &l<0|1>O       - Orientation SECOND (internally resets margins)
///   4. Esc &l<0|1|2>S     - Simplex / Duplex long-edge / Duplex short-edge
///   5. Esc &l<n>X         - Copies
///   6. Esc &u<dpi>D       - Unit of measure = <dpi> dots per inch
///   7. Esc &l0L           - Disable perforation skip (AFTER paper & orientation!)
///   8. Esc &l0E           - Top margin = 0 lines (AFTER paper & orientation!)
///   9. Esc *t<dpi>R       - Raster graphics resolution (DPI)
///  10. Esc *r0F           - Raster presentation = logical page orientation
///
/// Per page:
///   Esc *p0x0Y            - Cursor at logical origin (0, 0) — physical top edge
///   Esc *r<w>S            - Source raster width in pixels
///   Esc *r<h>T            - Source raster height (trimmed to ink bounds)
///   Esc *r1A              - Start raster graphics at current cursor position
///   Esc *b2M              - TIFF Rev. 4.0 PackBits compression
///   Esc *b<n>Y            - Y-offset (skip N blank white rows cleanly)
///   Esc *b<n>W <data>     - Transfer PackBits-compressed raster row
///   Esc *rC               - End raster graphics
///   0x0C                  - Form feed
class PclEncoderService {
  static const int _esc = 0x1B;
  static const int _formFeed = 0x0C;

  /// Builds the complete PCL 5e job header with textbook command ordering so
  /// paper size & orientation never wipe out top-margin=0 or perforation-skip=off.
  static Uint8List encodeJobHeader(PrintSettings settings) {
    final buffer = BytesBuilder(copy: false);
    buffer.add(_escSeq('E')); // 1. Reset printer state
    buffer.add(_escSeq('&l${_paperSizeCode(settings)}A')); // 2. Paper size FIRST
    buffer.add(_escSeq('&l${_orientationCode(settings)}O')); // 3. Orientation SECOND
    buffer.add(_escSeq('&l${_duplexCode(settings)}S')); // 4. Duplex mode
    buffer.add(_escSeq('&l${settings.copies.clamp(1, 99)}X')); // 5. Copies
    buffer.add(_escSeq('&u${settings.dpi}D')); // 6. Unit of measure = DPI
    buffer.add(_escSeq('&l0L')); // 7. Disable perforation skip (MUST follow A/O!)
    buffer.add(_escSeq('&l0E')); // 8. Top margin = 0 (MUST follow A/O!)
    buffer.add(_escSeq('*t${settings.dpi}R')); // 9. Raster resolution = DPI
    buffer.add(_escSeq('*r0F')); // 10. Logical orientation presentation
    return buffer.toBytes();
  }

  /// Builds the PCL 5e job footer (reset cleanly after final page).
  static Uint8List encodeJobFooter() {
    return _escSeq('E');
  }

  /// Encodes a single already-fitted page bitmap into PCL 5e raster commands.
  ///
  /// High-speed flat byte-buffer implementation:
  /// - Reads contiguous RGB/RGBA bytes directly (zero `getPixel()` object
  ///   overhead — 6x–10x faster at 600 DPI!).
  /// - Uses fast integer Rec. 601 luminance + ping-pong Floyd-Steinberg error
  ///   buffers (or crisp threshold for [HalftoneMode.crispText]).
  /// - Streams row-by-row progress via optional [onRowProgress] (`0.0..1.0`).
  static Uint8List encodeSinglePage(
    img.Image page,
    PrintSettings settings, {
    bool emitFormFeed = true,
    void Function(double progress)? onRowProgress,
  }) {
    final width = page.width;
    final height = page.height;
    final rowBytes = (width + 7) ~/ 8;
    final hasAlpha = page.hasAlpha;
    final channels = hasAlpha ? 4 : 3;
    final rawBytes = page.getBytes(
      order: hasAlpha ? img.ChannelOrder.rgba : img.ChannelOrder.rgb,
    );

    final useDithering = settings.halftoneMode == HalftoneMode.dithered;
    var currentErrors = useDithering ? Float32List(width + 2) : null;
    var nextErrors = useDithering ? Float32List(width + 2) : null;
    final rowBuf = Uint8List(rowBytes);

    final rowsBuffer = BytesBuilder(copy: false);
    var blankRowRun = 0;
    var lastInkRow = -1;

    // Emit progress roughly every 4% of rows (~25 updates per page).
    final progressStride = (height ~/ 25).clamp(1, height);

    for (var y = 0; y < height; y++) {
      rowBuf.fillRange(0, rowBytes, 0);
      var lastNonZeroByte = -1;
      var byteOffset = y * width * channels;

      if (useDithering) {
        final cur = currentErrors!;
        final nxt = nextErrors!;
        for (var x = 0; x < width; x++) {
          final r = rawBytes[byteOffset];
          final g = rawBytes[byteOffset + 1];
          final b = rawBytes[byteOffset + 2];
          var luma = ((77 * r + 150 * g + 29 * b) >> 8).toDouble();
          if (hasAlpha) {
            final a = rawBytes[byteOffset + 3];
            if (a < 255) {
              if (a == 0) {
                luma = 255.0;
              } else {
                final alpha = a / 255.0;
                luma = luma * alpha + 255.0 * (1.0 - alpha);
              }
            }
          }
          byteOffset += channels;

          final val = luma + cur[x + 1];
          final clamped = val < 0.0 ? 0.0 : (val > 255.0 ? 255.0 : val);
          final isBlack = clamped < 128.0;
          final quantized = isBlack ? 0.0 : 255.0;

          if (isBlack) {
            final byteIdx = x >> 3;
            rowBuf[byteIdx] |= (0x80 >> (x & 7));
            if (byteIdx > lastNonZeroByte) lastNonZeroByte = byteIdx;
          }

          final err = clamped - quantized;
          if (err != 0.0) {
            cur[x + 2] += err * 0.4375; // 7/16
            if (x > 0) nxt[x] += err * 0.1875; // 3/16
            nxt[x + 1] += err * 0.3125; // 5/16
            nxt[x + 2] += err * 0.0625; // 1/16
          }
        }

        final tmp = currentErrors;
        currentErrors = nextErrors;
        nextErrors = tmp;
        nextErrors.fillRange(0, width + 2, 0.0);
      } else {
        // Crisp high-contrast text mode: razor-sharp black edges, zero speckle.
        for (var x = 0; x < width; x++) {
          final r = rawBytes[byteOffset];
          final g = rawBytes[byteOffset + 1];
          final b = rawBytes[byteOffset + 2];
          var luma = (77 * r + 150 * g + 29 * b) >> 8;
          if (hasAlpha) {
            final a = rawBytes[byteOffset + 3];
            if (a < 255) {
              luma = a == 0
                  ? 255
                  : ((luma * a + 255 * (255 - a)) ~/ 255);
            }
          }
          byteOffset += channels;

          if (luma < 175) {
            final byteIdx = x >> 3;
            rowBuf[byteIdx] |= (0x80 >> (x & 7));
            if (byteIdx > lastNonZeroByte) lastNonZeroByte = byteIdx;
          }
        }
      }

      if (lastNonZeroByte == -1) {
        blankRowRun++;
      } else {
        if (blankRowRun > 0) {
          rowsBuffer.add(_escSeq('*b${blankRowRun}Y'));
          blankRowRun = 0;
        }
        final trimmedLen = lastNonZeroByte + 1;
        final compressed = packBitsEncode(rowBuf, trimmedLen);
        rowsBuffer.add(_escSeq('*b${compressed.length}W'));
        rowsBuffer.add(compressed);
        lastInkRow = y;
      }

      if (onRowProgress != null && (y % progressStride == 0 || y == height - 1)) {
        onRowProgress((y + 1) / height);
      }
    }

    // Tighten declared raster height to actual ink bounding box so we never
    // risk declaring a raster taller than the physical sheet.
    final declaredHeight = lastInkRow >= 0 ? (lastInkRow + 1) : height;

    final buffer = BytesBuilder(copy: false);
    buffer.add(_escSeq('*p0x0Y')); // Top-left of logical page (Y=0 physical top)
    buffer.add(_escSeq('*r${width}S')); // Source raster width
    buffer.add(_escSeq('*r${declaredHeight}T')); // Source raster height
    buffer.add(_escSeq('*r1A')); // Start raster graphics at CAP
    buffer.add(_escSeq('*b2M')); // TIFF Rev. 4.0 PackBits compression
    buffer.add(rowsBuffer.takeBytes());
    buffer.add(_escSeq('*rC')); // End raster graphics for this page
    if (emitFormFeed) {
      buffer.addByte(_formFeed);
    }
    return buffer.toBytes();
  }

  /// Encodes a complete list of already-selected, already-fitted sheet bitmaps
  /// into a single PCL 5e byte stream.
  static Uint8List encodeDocument({
    required List<img.Image> pages,
    required PrintSettings settings,
  }) {
    if (pages.isEmpty) {
      throw ArgumentError('Cannot encode an empty document (0 pages).');
    }

    final buffer = BytesBuilder(copy: false);
    buffer.add(encodeJobHeader(settings));

    for (final page in pages) {
      buffer.add(encodeSinglePage(page, settings, emitFormFeed: true));
    }

    buffer.add(encodeJobFooter());
    return buffer.toBytes();
  }

  /// Compresses `data[0..length)` using TIFF Rev. 4.0 PackBits (PCL mode 2).
  static Uint8List packBitsEncode(Uint8List data, [int? length]) {
    final len = length ?? data.length;
    if (len == 0) return Uint8List(0);

    final out = BytesBuilder(copy: false);
    var i = 0;

    while (i < len) {
      var runLen = 1;
      final b = data[i];
      while (i + runLen < len && runLen < 128 && data[i + runLen] == b) {
        runLen++;
      }

      if (runLen >= 3 || (runLen == 2 && i + runLen == len)) {
        out.addByte((1 - runLen) & 0xFF);
        out.addByte(b);
        i += runLen;
      } else {
        final litStart = i;
        var litLen = 0;
        while (i < len && litLen < 128) {
          if (i + 2 < len && data[i] == data[i + 1] && data[i] == data[i + 2]) {
            break;
          }
          i++;
          litLen++;
        }
        out.addByte(litLen - 1);
        for (var k = litStart; k < litStart + litLen; k++) {
          out.addByte(data[k]);
        }
      }
    }

    return out.toBytes();
  }

  /// Decodes a TIFF PackBits byte stream (used by unit tests for lossless check).
  static Uint8List packBitsDecode(Uint8List compressed) {
    final out = BytesBuilder(copy: false);
    var i = 0;
    while (i < compressed.length) {
      final raw = compressed[i++];
      if (raw == 128) {
        continue;
      } else if (raw < 128) {
        final count = raw + 1;
        for (var k = 0; k < count && i < compressed.length; k++) {
          out.addByte(compressed[i++]);
        }
      } else {
        final count = 257 - raw;
        if (i < compressed.length) {
          final val = compressed[i++];
          for (var k = 0; k < count; k++) {
            out.addByte(val);
          }
        }
      }
    }
    return out.toBytes();
  }

  /// Generates a crisp diagnostic test page bitmap (alignment frame, grayscale
  /// dithering gradient ramp, and printer info) inside safe printable bounds.
  static img.Image generateTestPageBitmap({
    required PrintSettings settings,
    required String printerAddress,
  }) {
    final (w, h) = settings.logicalCanvasPx;
    final canvas = img.Image(width: w, height: h, numChannels: 3);
    img.fill(canvas, color: img.ColorRgb8(255, 255, 255));

    final padX = (0.28 * settings.dpi).round();
    final padY = (0.45 * settings.dpi).round();
    final black = img.ColorRgb8(0, 0, 0);

    // Outer registration frame (verifies top, bottom, left, right margins)
    img.drawRect(
      canvas,
      x1: padX,
      y1: padY,
      x2: w - padX,
      y2: h - padY,
      color: black,
      thickness: (settings.dpi ~/ 100).clamp(2, 8),
    );

    final crossSize = (0.22 * settings.dpi).round();
    void drawCross(int cx, int cy) {
      img.drawLine(canvas, x1: cx - crossSize, y1: cy, x2: cx + crossSize, y2: cy, color: black, thickness: 3);
      img.drawLine(canvas, x1: cx, y1: cy - crossSize, x2: cx, y2: cy + crossSize, color: black, thickness: 3);
    }

    drawCross(padX + crossSize * 2, padY + crossSize * 2);
    drawCross(w - padX - crossSize * 2, padY + crossSize * 2);
    drawCross(padX + crossSize * 2, h - padY - crossSize * 2);
    drawCross(w - padX - crossSize * 2, h - padY - crossSize * 2);

    final innerLeft = padX + (0.35 * settings.dpi).round();
    final innerRight = w - padX - (0.35 * settings.dpi).round();
    final innerW = (innerRight - innerLeft).clamp(100, w);

    final headerTop = padY + (0.45 * settings.dpi).round();
    final headerH = (0.55 * settings.dpi).round();
    img.fillRect(
      canvas,
      x1: innerLeft,
      y1: headerTop,
      x2: innerRight,
      y2: headerTop + headerH,
      color: img.ColorRgb8(25, 25, 25),
    );
    img.drawString(
      canvas,
      'WIFI PRINTER - PCL 5E DIAGNOSTIC TEST PAGE',
      font: img.arial48,
      x: innerLeft + (0.2 * settings.dpi).round(),
      y: headerTop + ((headerH - 48) ~/ 2).clamp(4, headerH),
      color: img.ColorRgb8(255, 255, 255),
    );

    final infoY = headerTop + headerH + (0.35 * settings.dpi).round();
    final lineStep = (0.3 * settings.dpi).round();
    final infoLines = [
      'Target Printer : $printerAddress',
      'Paper & Layout : ${settings.paperSizeLabel} (${settings.layout.name})',
      'Resolution     : ${settings.dpi} DPI  |  Compression: TIFF PackBits (Mode 2)',
      'Logical Canvas : ${w}x$h px',
      'Status         : If all 4 border edges are visible, alignment is exact!',
    ];
    for (var i = 0; i < infoLines.length; i++) {
      img.drawString(
        canvas,
        infoLines[i],
        font: img.arial24,
        x: innerLeft,
        y: infoY + i * lineStep,
        color: black,
      );
    }

    // Smooth grayscale ramp
    final rampTop = infoY + infoLines.length * lineStep + (0.45 * settings.dpi).round();
    final rampH = (0.9 * settings.dpi).round();
    for (var x = 0; x < innerW; x++) {
      final shade = ((x * 255) ~/ innerW).clamp(0, 255);
      final col = img.ColorRgb8(shade, shade, shade);
      img.drawLine(
        canvas,
        x1: innerLeft + x,
        y1: rampTop,
        x2: innerLeft + x,
        y2: rampTop + rampH,
        color: col,
      );
    }
    img.drawRect(
      canvas,
      x1: innerLeft,
      y1: rampTop,
      x2: innerRight,
      y2: rampTop + rampH,
      color: black,
      thickness: 3,
    );

    // 10-step discrete gray patches
    final patchTop = rampTop + rampH + (0.35 * settings.dpi).round();
    final patchH = (0.65 * settings.dpi).round();
    const steps = 10;
    final stepW = innerW ~/ steps;
    for (var s = 0; s < steps; s++) {
      final shade = ((s * 255) ~/ (steps - 1)).clamp(0, 255);
      final x1 = innerLeft + s * stepW;
      final x2 = (s == steps - 1) ? innerRight : (x1 + stepW);
      img.fillRect(
        canvas,
        x1: x1,
        y1: patchTop,
        x2: x2,
        y2: patchTop + patchH,
        color: img.ColorRgb8(shade, shade, shade),
      );
      img.drawRect(
        canvas,
        x1: x1,
        y1: patchTop,
        x2: x2,
        y2: patchTop + patchH,
        color: black,
        thickness: 2,
      );
    }

    // Fine line-resolution pattern
    final linesTop = patchTop + patchH + (0.45 * settings.dpi).round();
    final linesBottom = (h - padY - (0.6 * settings.dpi).round()).clamp(linesTop + 50, h - padY);
    final stripeStep = (settings.dpi ~/ 30).clamp(6, 24);
    for (var y = linesTop; y < linesBottom; y += stripeStep) {
      img.drawLine(
        canvas,
        x1: innerLeft,
        y1: y,
        x2: innerLeft + (innerW ~/ 2) - 20,
        y2: y,
        color: black,
        thickness: 2,
      );
    }
    for (var x = innerLeft + (innerW ~/ 2) + 20; x < innerRight; x += stripeStep) {
      img.drawLine(
        canvas,
        x1: x,
        y1: linesTop,
        x2: x,
        y2: linesBottom,
        color: black,
        thickness: 2,
      );
    }

    return canvas;
  }

  static int _orientationCode(PrintSettings settings) {
    return settings.layout == PageLayout.portrait ? 0 : 1;
  }

  static int _duplexCode(PrintSettings settings) {
    if (!settings.duplex) return 0;
    return settings.duplexBinding == DuplexBinding.longEdge ? 1 : 2;
  }

  static int _paperSizeCode(PrintSettings settings) {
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
