import '../models/print_settings.dart';
import '../models/queued_file.dart';
import 'pcl_encoder_service.dart';
import 'page_fitting_service.dart';
import 'printer_socket_service.dart';
import 'rasterizer_service.dart';

enum PrintPipelineStage { rasterizing, encoding, sending, done, failed }

class PrintPipelineUpdate {
  final QueuedFile file;
  final PrintPipelineStage stage;
  final String? errorMessage;

  const PrintPipelineUpdate(this.file, this.stage, {this.errorMessage});
}

/// Ties FileValidatorService -> RasterizerService -> PclEncoderService ->
/// PrinterSocketService into one flow the UI can drive with a single
/// call, while still getting per-file progress callbacks for the
/// carousel UI (each file card shows its own status chip).
///
/// PRODUCT PRINCIPLE (repeated deliberately): never silently downgrade
/// a failure into "printed anyway." If rasterization or encoding throws,
/// STOP for that file, mark it failed, and do not send partial/garbage
/// bytes to the printer.
class PrintJobOrchestrator {
  static Future<void> runQueue({
    required List<QueuedFile> queue,
    required PrintSettings settings,
    required void Function(PrintPipelineUpdate update) onUpdate,
  }) async {
    // Check reachability once up front — no point rasterizing an entire
    // batch just to discover the printer is off.
    final reachable = await PrinterSocketService.isPrinterReachable();
    if (!reachable) {
      for (final file in queue) {
        onUpdate(PrintPipelineUpdate(
          file,
          PrintPipelineStage.failed,
          errorMessage: "Printer isn't reachable on the network. Nothing "
              'was sent.',
        ));
      }
      return;
    }

    for (final file in queue) {
      try {
        onUpdate(PrintPipelineUpdate(file, PrintPipelineStage.rasterizing));
        final pages = await RasterizerService.rasterize(
          filePath: file.filePath,
          fileType: file.fileType,
          settings: settings,
        );

        onUpdate(PrintPipelineUpdate(file, PrintPipelineStage.encoding));
        final fittedPages = pages
            .map((p) => PageFittingService.fitToPage(p.bitmap, settings))
            .toList();
        final pclBytes = PclEncoderService.encodeDocument(
          pages: fittedPages,
          settings: settings,
        );

        onUpdate(PrintPipelineUpdate(file, PrintPipelineStage.sending));
        final result = await PrinterSocketService.sendPrintJob(
          pclData: pclBytes,
        );

        if (result.success) {
          onUpdate(PrintPipelineUpdate(file, PrintPipelineStage.done));
        } else {
          onUpdate(PrintPipelineUpdate(
            file,
            PrintPipelineStage.failed,
            errorMessage: PrinterSocketService.messageFor(
              result.failureReason!,
            ),
          ));
          // PRODUCT DECISION POINT for the agent: stop the whole batch on
          // first failure, or continue to the next file? Continuing is
          // implemented below (comment out the `break` line to change).
        }
      } catch (e) {
        onUpdate(PrintPipelineUpdate(
          file,
          PrintPipelineStage.failed,
          errorMessage: 'Could not prepare this file for printing: $e',
        ));
        // Deliberately continue to the next file in the batch rather
        // than aborting the whole queue over one bad file.
        continue;
      }
    }
  }
}
