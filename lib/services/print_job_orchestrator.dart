import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import 'package:uuid/uuid.dart';

import '../models/print_settings.dart';
import '../models/queued_file.dart';
import 'page_fitting_service.dart';
import 'pcl_encoder_service.dart';
import 'printer_settings_service.dart';
import 'printer_socket_service.dart';
import 'rasterizer_service.dart';

enum PrintPipelineStage { rasterizing, encoding, sending, done, failed }

class PrintPipelineUpdate {
  final QueuedFile file;
  final PrintPipelineStage stage;
  final double progress;
  final String? detail;
  final String? errorMessage;

  const PrintPipelineUpdate(
    this.file,
    this.stage, {
    this.progress = 0.0,
    this.detail,
    this.errorMessage,
  });
}

class PrintBatchSummary {
  final int succeeded;
  final int failed;
  final bool cancelled;

  const PrintBatchSummary({
    required this.succeeded,
    required this.failed,
    required this.cancelled,
  });
}

/// Top-level message sent into the sheet-encoding worker isolate.
class _SheetEncodeRequest {
  final SendPort replyPort;
  final List<img.Image> bitmaps;
  final PrintSettings settings;
  final int sourceDpi;

  const _SheetEncodeRequest({
    required this.replyPort,
    required this.bitmaps,
    required this.settings,
    required this.sourceDpi,
  });
}

/// Top-level worker entry point for [Isolate.spawn] — strictly isolated from
/// any UI state/closures, streams real fit + row-by-row PCL encoding progress
/// back to the main isolate, and returns bytes via zero-copy
/// [TransferableTypedData].
void _sheetEncodeIsolateEntry(_SheetEncodeRequest req) {
  try {
    req.replyPort.send(const ('phase', 0.05, 'Fitting to page...'));
    final composed = PageFittingService.composeSheets(
      req.bitmaps,
      req.settings,
      sourceDpi: req.sourceDpi,
    );
    req.replyPort.send(const ('phase', 0.25, 'Encoding PCL 5e...'));

    final sheetPcl = PclEncoderService.encodeSinglePage(
      composed.first,
      req.settings,
      emitFormFeed: true,
      onRowProgress: (rowFrac) {
        final pct = (rowFrac * 100).round();
        req.replyPort.send((
          'phase',
          0.25 + rowFrac * 0.75,
          'Encoding PCL 5e ($pct%)...',
        ));
      },
    );

    req.replyPort.send((
      'done',
      TransferableTypedData.fromList([sheetPcl]),
    ));
  } catch (e, st) {
    req.replyPort.send(('error', '$e\n$st'));
  }
}

/// Orchestrates RasterizerService -> PageFittingService (with N-up) ->
/// PclEncoderService (PackBits in background isolate with real row-by-row
/// progress streaming) -> PrinterSocketService with granular feedback,
/// cooperative cancellation, and print history.
class PrintJobOrchestrator {
  static Future<PrintBatchSummary> runQueue({
    required List<QueuedFile> queue,
    required PrintSettings settings,
    required void Function(PrintPipelineUpdate update) onUpdate,
    PrintCancellationToken? cancellationToken,
    bool onlyRetryFailed = false,
  }) async {
    final snapshot = List<QueuedFile>.of(queue);
    final targets = onlyRetryFailed
        ? snapshot.where((f) => f.status != QueuedFileStatus.ready).toList()
        : snapshot;

    if (targets.isEmpty) {
      return const PrintBatchSummary(succeeded: 0, failed: 0, cancelled: false);
    }

    // Inform UI right away while probing printer so progress feels instant.
    onUpdate(PrintPipelineUpdate(
      targets.first,
      PrintPipelineStage.rasterizing,
      progress: 0.02,
      detail: 'Connecting to printer...',
    ));

    final probe = await PrinterSocketService.probePrinter();
    if (!probe.reachable) {
      for (final file in targets) {
        onUpdate(PrintPipelineUpdate(
          file,
          PrintPipelineStage.failed,
          errorMessage: probe.message,
        ));
      }
      return PrintBatchSummary(
        succeeded: 0,
        failed: targets.length,
        cancelled: false,
      );
    }

    final printerAddress = '${probe.ip}:${probe.port}';
    var succeeded = 0;
    var failed = 0;
    var cancelled = false;

    for (final file in targets) {
      if (cancellationToken?.isCancelled == true) {
        cancelled = true;
        break;
      }

      var encodedPageCount = file.pageCount > 0 ? file.pageCount : 1;

      try {
        // --- 1. Rasterize (0.04 -> 0.28) ---
        onUpdate(PrintPipelineUpdate(
          file,
          PrintPipelineStage.rasterizing,
          progress: 0.06,
          detail: file.fileType.isDirectImage
              ? 'Decoding image...'
              : 'Preparing ${file.fileType.displayLabel}...',
        ));

        final pages = await RasterizerService.rasterize(
          filePath: file.filePath,
          fileType: file.fileType,
          settings: settings,
          onPageProgress: (cur, total) {
            final frac = total > 0 ? (cur / total) : 1.0;
            onUpdate(PrintPipelineUpdate(
              file,
              PrintPipelineStage.rasterizing,
              progress: 0.06 + frac * 0.22,
              detail: total > 1
                  ? 'Rendering page $cur of $total...'
                  : (cur == 0 ? 'Decoding image...' : 'Image ready'),
            ));
          },
        );

        if (cancellationToken?.isCancelled == true) {
          cancelled = true;
          onUpdate(PrintPipelineUpdate(
            file,
            PrintPipelineStage.failed,
            errorMessage: 'Print cancelled.',
          ));
          break;
        }

        if (pages.isEmpty) {
          throw RasterizationException('No pages matched the selected range.');
        }

        encodedPageCount = pages.length;

        // --- 2. Fit + N-up + PCL 5e PackBits Encode with streamed isolate progress (0.28 -> 0.72) ---
        final nUp = settings.pagesPerSheet.clamp(1, 4);
        final sheetCount = (pages.length + nUp - 1) ~/ nUp;
        final pclBuilder = BytesBuilder(copy: false);
        pclBuilder.add(PclEncoderService.encodeJobHeader(settings));

        for (var sheetIdx = 0; sheetIdx < sheetCount; sheetIdx++) {
          if (cancellationToken?.isCancelled == true) {
            cancelled = true;
            break;
          }

          final start = sheetIdx * nUp;
          final end = (start + nUp).clamp(0, pages.length);
          final batchPages = pages.sublist(start, end);
          final sourceDpi = batchPages.first.sourceDpi;
          final bitmaps = [for (final p in batchPages) p.bitmap];

          final sheetBase = 0.28 + (sheetIdx / sheetCount) * 0.44;
          final sheetSpan = 0.44 / sheetCount;

          onUpdate(PrintPipelineUpdate(
            file,
            PrintPipelineStage.encoding,
            progress: sheetBase,
            detail: sheetCount > 1
                ? 'Fitting sheet ${sheetIdx + 1} of $sheetCount...'
                : 'Fitting to ${settings.paperSizeLabel}...',
          ));

          final sheetPcl = await _encodeSheetWithProgress(
            bitmaps: bitmaps,
            settings: settings,
            sourceDpi: sourceDpi,
            cancellationToken: cancellationToken,
            onProgress: (sheetFrac, phaseText) {
              final label = sheetCount > 1
                  ? 'Sheet ${sheetIdx + 1}/$sheetCount • $phaseText'
                  : phaseText;
              onUpdate(PrintPipelineUpdate(
                file,
                PrintPipelineStage.encoding,
                progress: (sheetBase + sheetFrac * sheetSpan).clamp(0.28, 0.72),
                detail: label,
              ));
            },
          );

          if (sheetPcl == null) {
            cancelled = true;
            break;
          }

          pclBuilder.add(sheetPcl);
        }

        if (cancelled) {
          onUpdate(PrintPipelineUpdate(
            file,
            PrintPipelineStage.failed,
            errorMessage: 'Print cancelled.',
          ));
          break;
        }

        pclBuilder.add(PclEncoderService.encodeJobFooter());
        final pclBytes = pclBuilder.toBytes();

        // --- 3. Send over raw JetDirect TCP socket (0.72 -> 1.00) ---
        final totalKb = (pclBytes.length / 1024).ceil().clamp(1, 999999);
        onUpdate(PrintPipelineUpdate(
          file,
          PrintPipelineStage.sending,
          progress: 0.73,
          detail: 'Sending 0 / $totalKb KB...',
        ));

        final result = await PrinterSocketService.sendPrintJob(
          pclData: pclBytes,
          printerIp: probe.ip,
          printerPort: probe.port,
          cancellationToken: cancellationToken,
          onProgress: (sent, total) {
            final frac = total > 0 ? (sent / total) : 1.0;
            final sentKb = (sent / 1024).round();
            final isFinishing = sent >= total;
            onUpdate(PrintPipelineUpdate(
              file,
              PrintPipelineStage.sending,
              progress: (0.73 + frac * 0.25).clamp(0.73, 0.98),
              detail: isFinishing
                  ? 'Finishing handoff ($totalKb KB)...'
                  : 'Sending $sentKb / $totalKb KB...',
            ));
          },
        );

        if (result.success) {
          succeeded++;
          onUpdate(PrintPipelineUpdate(
            file,
            PrintPipelineStage.done,
            progress: 1.0,
            detail: 'Sent to printer ($totalKb KB)',
          ));
          await _safeRecordHistory(
            file: file,
            pageCount: encodedPageCount,
            copies: settings.copies,
            printerAddress: printerAddress,
            success: true,
          );
        } else if (result.failureReason == PrintJobFailureReason.cancelled) {
          cancelled = true;
          onUpdate(PrintPipelineUpdate(
            file,
            PrintPipelineStage.failed,
            errorMessage: 'Print cancelled.',
          ));
          break;
        } else {
          failed++;
          final msg = PrinterSocketService.messageFor(
            result.failureReason ?? PrintJobFailureReason.unknown,
            ip: probe.ip,
            port: probe.port,
          );
          onUpdate(PrintPipelineUpdate(
            file,
            PrintPipelineStage.failed,
            errorMessage: msg,
          ));
          await _safeRecordHistory(
            file: file,
            pageCount: encodedPageCount,
            copies: settings.copies,
            printerAddress: printerAddress,
            success: false,
            errorMessage: msg,
          );
        }
      } catch (e) {
        failed++;
        final msg = e is RasterizationException
            ? e.message
            : 'Could not prepare this file for printing: $e';
        onUpdate(PrintPipelineUpdate(
          file,
          PrintPipelineStage.failed,
          errorMessage: msg,
        ));
        await _safeRecordHistory(
          file: file,
          pageCount: encodedPageCount,
          copies: settings.copies,
          printerAddress: printerAddress,
          success: false,
          errorMessage: msg,
        );
        // Deliberately continue to next file in batch (locked decision #8).
      }
    }

    return PrintBatchSummary(
      succeeded: succeeded,
      failed: failed,
      cancelled: cancelled,
    );
  }

  /// Spawns a dedicated isolate that streams live fit + row-by-row PCL encoding
  /// progress back to the UI and supports immediate kill on cancellation.
  static Future<Uint8List?> _encodeSheetWithProgress({
    required List<img.Image> bitmaps,
    required PrintSettings settings,
    required int sourceDpi,
    required void Function(double fraction, String detail) onProgress,
    PrintCancellationToken? cancellationToken,
  }) async {
    final receivePort = ReceivePort();
    final completer = Completer<Uint8List?>();
    Isolate? worker;
    Timer? cancelPoller;

    try {
      worker = await Isolate.spawn<_SheetEncodeRequest>(
        _sheetEncodeIsolateEntry,
        _SheetEncodeRequest(
          replyPort: receivePort.sendPort,
          bitmaps: bitmaps,
          settings: settings,
          sourceDpi: sourceDpi,
        ),
        debugName: 'pcl_sheet_encoder',
      );

      if (cancellationToken != null) {
        cancelPoller = Timer.periodic(const Duration(milliseconds: 120), (_) {
          if (cancellationToken.isCancelled && !completer.isCompleted) {
            worker?.kill(priority: Isolate.immediate);
            completer.complete(null);
          }
        });
      }

      receivePort.listen((message) {
        if (completer.isCompleted) return;
        if (message is (String, double, String) && message.$1 == 'phase') {
          onProgress(message.$2, message.$3);
        } else if (message is (String, TransferableTypedData) &&
            message.$1 == 'done') {
          completer.complete(message.$2.materialize().asUint8List());
        } else if (message is (String, String) && message.$1 == 'error') {
          completer.completeError(Exception(message.$2));
        }
      });

      return await completer.future;
    } finally {
      cancelPoller?.cancel();
      receivePort.close();
      worker?.kill(priority: Isolate.immediate);
    }
  }

  /// Generates and prints a 1-page diagnostic test sheet to verify printer
  /// connection, centering, resolution, and dithering quality.
  static Future<PrintJobResult> sendTestPage({
    String? ip,
    int? port,
    PaperSize paperSize = PaperSize.a4,
  }) async {
    final addr = await PrinterSettingsService.getPrinterAddress();
    final targetIp = ip ?? addr.ip;
    final targetPort = port ?? addr.port;
    final addressLabel = '$targetIp:$targetPort';

    final settings = PrintSettings(
      paperSize: paperSize,
      dpi: 300,
      duplex: false,
      halftoneMode: HalftoneMode.dithered,
    );

    final pclBytes = await _encodeTestPageInIsolate(
      settings: settings,
      printerAddress: addressLabel,
    );

    return PrinterSocketService.sendPrintJob(
      pclData: pclBytes,
      printerIp: targetIp,
      printerPort: targetPort,
    );
  }

  static Future<Uint8List> _encodeTestPageInIsolate({
    required PrintSettings settings,
    required String printerAddress,
  }) {
    return Isolate.run(() {
      final page = PclEncoderService.generateTestPageBitmap(
        settings: settings,
        printerAddress: printerAddress,
      );
      return PclEncoderService.encodeDocument(
        pages: [page],
        settings: settings,
      );
    });
  }

  static Future<void> _safeRecordHistory({
    required QueuedFile file,
    required int pageCount,
    required int copies,
    required String printerAddress,
    required bool success,
    String? errorMessage,
  }) async {
    try {
      await PrinterSettingsService.recordHistory(
        PrintHistoryEntry(
          id: const Uuid().v4(),
          fileName: file.fileName,
          filePath: file.filePath,
          timestamp: DateTime.now(),
          pageCount: pageCount,
          copies: copies,
          printerAddress: printerAddress,
          success: success,
          errorMessage: errorMessage,
        ),
      );
    } catch (_) {
      // Never fail a print job because history storage failed.
    }
  }
}
