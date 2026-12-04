import 'package:flutter_test/flutter_test.dart';
import 'package:wifi_printer_app/models/file_type.dart';
import 'package:wifi_printer_app/services/file_validator_service.dart';

void main() {
  group('FileValidatorService', () {
    test('accepts all direct-raster image formats case-insensitively', () {
      for (final ext in ['png', 'JPG', 'jpeg', 'bmp', 'gif', 'webp', 'tif', 'TIFF']) {
        final res = FileValidatorService.validate('/storage/emulated/0/photo.$ext');
        expect(res, isA<FileValidationAccepted>());
        expect(
          (res as FileValidationAccepted).fileType.strategy,
          equals(RenderStrategy.directRaster),
        );
      }
    });

    test('accepts all document and plain-text/code formats', () {
      for (final ext in [
        'pdf', 'svg', 'md', 'markdown', 'csv', 'txt', 'log', 'json',
        'dart', 'py', 'js', 'ts', 'kt', 'java', 'xml', 'yaml', 'yml', 'sql',
      ]) {
        final res = FileValidatorService.validate('C:\\Users\\demo\\file.$ext');
        expect(res, isA<FileValidationAccepted>(), reason: 'Expected .$ext accepted');
        expect(
          (res as FileValidationAccepted).fileType.strategy,
          equals(RenderStrategy.widgetRender),
        );
      }
    });

    test('permanently rejects Office, EPUB, and HTML formats with clear reason', () {
      for (final ext in ['docx', 'doc', 'pptx', 'ppt', 'xlsx', 'xls', 'epub', 'html', 'htm']) {
        final res = FileValidatorService.validate('/downloads/report.$ext');
        expect(res, isA<FileValidationRejected>(), reason: 'Expected .$ext rejected');
        final reason = (res as FileValidationRejected).reason;
        expect(reason, contains('report.$ext'));
      }
    });

    test('rejects unknown and extensionless files', () {
      expect(
        FileValidatorService.validate('/downloads/archive.zip'),
        isA<FileValidationRejected>(),
      );
      expect(
        FileValidatorService.validate('/downloads/README'),
        isA<FileValidationRejected>(),
      );
    });

    test('validateBatch separates accepted and rejected paths cleanly', () {
      final batch = FileValidatorService.validateBatch([
        '/tmp/a.pdf',
        '/tmp/b.docx',
        'D:\\docs\\c.png',
        '/tmp/d.html',
      ]);
      expect(batch.acceptedPaths, equals(['/tmp/a.pdf', 'D:\\docs\\c.png']));
      expect(batch.rejectionMessages, hasLength(2));
      expect(batch.rejectionMessages[0], contains('b.docx'));
      expect(batch.rejectionMessages[1], contains('d.html'));
    });
  });
}
