import 'package:path/path.dart' as p;
import '../models/file_type.dart';

/// Result of attempting to add a file to the print queue.
/// PRODUCT DECISION: an unsupported file is rejected immediately and is
/// NEVER added to the carousel/queue — no silent skipping, no partial add.
sealed class FileValidationResult {
  const FileValidationResult();
}

class FileValidationAccepted extends FileValidationResult {
  final SupportedFileType fileType;
  const FileValidationAccepted(this.fileType);
}

class FileValidationRejected extends FileValidationResult {
  final String reason;
  const FileValidationRejected(this.reason);
}

// ---------------------------------------------------------------------------
// Top-level helpers (the old extension static-method approach caused
// "undefined method" errors when called from within the same file).
// ---------------------------------------------------------------------------
FileValidationRejected _rejectedUnknown(String fileName) {
  return FileValidationRejected(
    '"$fileName" has an unrecognized file type and can\'t be printed.',
  );
}

FileValidationRejected _rejectedKnown(
  String fileName,
  SupportedFileType type,
) {
  // Specific, honest messaging — no vague "unsupported format" text.
  // DOCX/PPTX get a slightly different message per product decision
  // (always rejected, no exceptions, clear reason why).
  if (type.extension == 'docx' || type.extension == 'doc') {
    return FileValidationRejected(
      '"$fileName" is a Word document. This app can\'t print Word files '
      'accurately, so it won\'t print it at all. Open it in Word or WPS '
      'to print instead.',
    );
  }
  if (type.extension == 'pptx' || type.extension == 'ppt') {
    return FileValidationRejected(
      '"$fileName" is a PowerPoint file. This app can\'t print '
      'PowerPoint files accurately, so it won\'t print it at all. Open it '
      'in PowerPoint or WPS to print instead.',
    );
  }
  if (type.extension == 'xlsx' || type.extension == 'xls') {
    return FileValidationRejected(
      '"$fileName" is an Excel spreadsheet. This app can\'t print '
      'spreadsheets accurately, so it won\'t print it at all. Open it in '
      'Excel or WPS to print instead.',
    );
  }
  return FileValidationRejected(
    '"$fileName" (${type.displayLabel}) isn\'t supported by this app.',
  );
}

class FileValidatorService {
  /// Validates a single file path. Extension-based check only (per product
  /// decision — no magic-byte sniffing for v1).
  static FileValidationResult validate(String filePath) {
    final fileName = extractFileName(filePath);

    final type = lookupFileType(fileName);

    if (type == null) {
      return _rejectedUnknown(fileName);
    }

    if (type.strategy == RenderStrategy.rejected) {
      return _rejectedKnown(fileName, type);
    }

    return FileValidationAccepted(type);
  }

  /// Cross-platform basename extraction (handles Unix `/`, Windows `\`, and
  /// URL-encoded segments cleanly).
  static String extractFileName(String filePath) {
    final normalized = filePath.replaceAll('\\', '/');
    final name = p.posix.basename(normalized);
    return name.isEmpty ? filePath : name;
  }

  /// Convenience: validates a whole batch (e.g. ACTION_SEND_MULTIPLE),
  /// returning accepted files and a list of rejection messages to show
  /// the user in one summary, rather than one dialog per bad file.
  static ({List<String> acceptedPaths, List<String> rejectionMessages})
      validateBatch(List<String> filePaths) {
    final accepted = <String>[];
    final rejections = <String>[];

    for (final path in filePaths) {
      final result = validate(path);
      switch (result) {
        case FileValidationAccepted():
          accepted.add(path);
        case FileValidationRejected(reason: final reason):
          rejections.add(reason);
      }
    }

    return (acceptedPaths: accepted, rejectionMessages: rejections);
  }
}