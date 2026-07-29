import 'file_type.dart';

enum QueuedFileStatus { pending, rasterizing, encoding, sending, ready, failed }

/// One entry in the horizontally-swipeable print queue/carousel.
/// The '+' card at the end of the carousel is a UI-only affordance,
/// not represented here — see PrintQueueScreen.
class QueuedFile {
  final String id; // uuid, generated on add
  final String filePath; // absolute path on device (from file_picker or share intent)
  final String fileName;
  final SupportedFileType fileType;
  QueuedFileStatus status;
  String? errorMessage;

  /// Populated once rasterization succeeds — one entry per physical page.
  /// Each entry is a path to a cached raw bitmap file (RGB/Grayscale bytes)
  /// ready for PCL encoding. Kept as file paths, not in-memory bytes, to
  /// avoid holding large buffers for multi-file batches.
  List<String> renderedPagePaths;

  QueuedFile({
    required this.id,
    required this.filePath,
    required this.fileName,
    required this.fileType,
    this.status = QueuedFileStatus.pending,
    this.errorMessage,
    List<String>? renderedPagePaths,
  }) : renderedPagePaths = renderedPagePaths ?? [];

  int get pageCount => renderedPagePaths.length;
}
