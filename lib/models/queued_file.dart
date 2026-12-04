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

  /// Per-file pipeline progress (0.0 to 1.0) while active.
  double progress;

  /// Human-readable live status detail (e.g. "Page 2 of 5", "Sending 68%").
  String? statusDetail;

  /// Total page count detected during preview preparation (null until known).
  int? totalPageCount;

  /// True while the background thumbnail / page-count probe is running.
  bool isLoadingPreview;

  /// Path to a cached low-res PNG preview of page 1 (for PDFs, SVGs,
  /// Markdown, CSV, plain text, and EXIF-normalized images).
  String? previewPath;

  /// Cached preview PNG paths for each page (populated lazily for full preview).
  List<String> renderedPagePaths;

  QueuedFile({
    required this.id,
    required this.filePath,
    required this.fileName,
    required this.fileType,
    this.status = QueuedFileStatus.pending,
    this.errorMessage,
    this.progress = 0.0,
    this.statusDetail,
    this.totalPageCount,
    this.isLoadingPreview = false,
    this.previewPath,
    List<String>? renderedPagePaths,
  }) : renderedPagePaths = renderedPagePaths ?? [];

  int get pageCount =>
      totalPageCount ??
      (renderedPagePaths.isNotEmpty
          ? renderedPagePaths.length
          : (fileType.isDirectImage || fileType.isSvg ? 1 : 0));
}
