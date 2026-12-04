import 'package:flutter_test/flutter_test.dart';
import 'package:wifi_printer_app/models/print_settings.dart';
import 'package:wifi_printer_app/utils/page_range_parser.dart';

void main() {
  group('PageRangeParser.parseCustomRange', () {
    test('parses single pages, ranges, spaces, and deduplicates sorted', () {
      expect(
        PageRangeParser.parseCustomRange('5, 1-3, 2, 8-10', 12),
        equals([1, 2, 3, 5, 8, 9, 10]),
      );
    });

    test('handles reversed ranges gracefully', () {
      expect(
        PageRangeParser.parseCustomRange('5-3', 10),
        equals([3, 4, 5]),
      );
    });

    test('clamps out-of-range page numbers cleanly', () {
      expect(
        PageRangeParser.parseCustomRange('0, 1, 3-20', 4),
        equals([1, 3, 4]),
      );
      expect(PageRangeParser.parseCustomRange('99', 3), isEmpty);
    });
  });

  group('PageRangeParser.resolvePageNumbers', () {
    test('all / oddOnly / evenOnly / custom', () {
      expect(
        PageRangeParser.resolvePageNumbers(
          totalPages: 5,
          settings: PrintSettings(pageRangeMode: PageRangeMode.all),
        ),
        equals([1, 2, 3, 4, 5]),
      );
      expect(
        PageRangeParser.resolvePageNumbers(
          totalPages: 5,
          settings: PrintSettings(pageRangeMode: PageRangeMode.oddOnly),
        ),
        equals([1, 3, 5]),
      );
      expect(
        PageRangeParser.resolvePageNumbers(
          totalPages: 5,
          settings: PrintSettings(pageRangeMode: PageRangeMode.evenOnly),
        ),
        equals([2, 4]),
      );
      expect(
        PageRangeParser.resolvePageNumbers(
          totalPages: 1,
          settings: PrintSettings(pageRangeMode: PageRangeMode.evenOnly),
        ),
        isEmpty,
      );
      expect(
        PageRangeParser.resolvePageNumbers(
          totalPages: 6,
          settings: PrintSettings(
            pageRangeMode: PageRangeMode.custom,
            customPageRange: '3-5',
          ),
        ),
        equals([3, 4, 5]),
      );
    });
  });

  group('PageRangeParser.validateCustomRangeSyntax', () {
    test('accepts valid ranges and rejects invalid syntax', () {
      expect(PageRangeParser.validateCustomRangeSyntax('1'), isNull);
      expect(PageRangeParser.validateCustomRangeSyntax('1-5, 8, 11-13'), isNull);
      expect(PageRangeParser.validateCustomRangeSyntax(''), isNotNull);
      expect(PageRangeParser.validateCustomRangeSyntax('abc'), isNotNull);
      expect(PageRangeParser.validateCustomRangeSyntax('1-3,'), isNotNull);
      expect(PageRangeParser.validateCustomRangeSyntax('0-3'), isNotNull);
    });
  });

  group('PageRangeParser.estimatePhysicalSheets', () {
    test('calculates sheets accurately across N-up, duplex, and copies', () {
      expect(
        PageRangeParser.estimatePhysicalSheets(
          selectedPageCount: 5,
          settings: PrintSettings(pagesPerSheet: 1, duplex: false, copies: 1),
        ),
        equals(5),
      );
      expect(
        PageRangeParser.estimatePhysicalSheets(
          selectedPageCount: 5,
          settings: PrintSettings(pagesPerSheet: 2, duplex: false, copies: 1),
        ),
        equals(3),
      );
      expect(
        PageRangeParser.estimatePhysicalSheets(
          selectedPageCount: 5,
          settings: PrintSettings(pagesPerSheet: 2, duplex: true, copies: 1),
        ),
        equals(2), // 3 sides -> ceil(3/2) = 2 sheets
      );
      expect(
        PageRangeParser.estimatePhysicalSheets(
          selectedPageCount: 8,
          settings: PrintSettings(pagesPerSheet: 4, duplex: true, copies: 3),
        ),
        equals(3), // 8 pages @ 4-up = 2 sides -> 1 duplex sheet * 3 copies = 3
      );
    });
  });
}
