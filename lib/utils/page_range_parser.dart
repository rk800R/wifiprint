import '../models/print_settings.dart';

/// Single source of truth for page-range parsing, validation, selection,
/// and physical sheet estimation.
///
/// Previously page-range filtering ran in BOTH RasterizerService AND
/// PclEncoderService, silently dropping pages (e.g. selecting "Custom: 5"
/// produced 0 pages). Filtering now happens exactly once via this helper.
class PageRangeParser {
  PageRangeParser._();

  /// Parses strings like `"1-5, 8, 11-13"` into a sorted, deduplicated list
  /// of 1-indexed page numbers clamped to `[1, totalPages]`.
  ///
  /// Handles reversed ranges (`"5-3"` -> `[3, 4, 5]`) gracefully.
  static List<int> parseCustomRange(String input, int totalPages) {
    if (totalPages <= 0) return const [];
    final result = <int>{};
    for (final rawPart in input.split(',')) {
      final part = rawPart.trim();
      if (part.isEmpty) continue;
      if (part.contains('-')) {
        final bounds = part.split('-');
        if (bounds.length != 2) continue;
        final a = int.tryParse(bounds[0].trim());
        final b = int.tryParse(bounds[1].trim());
        if (a == null || b == null) continue;
        final start = a <= b ? a : b;
        final end = a <= b ? b : a;
        for (var i = start; i <= end; i++) {
          if (i >= 1 && i <= totalPages) result.add(i);
        }
      } else {
        final page = int.tryParse(part);
        if (page != null && page >= 1 && page <= totalPages) {
          result.add(page);
        }
      }
    }
    final sorted = result.toList()..sort();
    return sorted;
  }

  /// Resolves the 1-indexed page numbers to print for a document with
  /// [totalPages] pages under [settings].
  static List<int> resolvePageNumbers({
    required int totalPages,
    required PrintSettings settings,
  }) {
    if (totalPages <= 0) return const [];
    switch (settings.pageRangeMode) {
      case PageRangeMode.all:
        return [for (var i = 1; i <= totalPages; i++) i];
      case PageRangeMode.oddOnly:
        return [
          for (var i = 1; i <= totalPages; i++)
            if (i.isOdd) i,
        ];
      case PageRangeMode.evenOnly:
        return [
          for (var i = 1; i <= totalPages; i++)
            if (i.isEven) i,
        ];
      case PageRangeMode.custom:
        return parseCustomRange(settings.customPageRange, totalPages);
    }
  }

  /// Selects items from a 0-indexed list according to [settings].
  static List<T> selectPages<T>(List<T> pages, PrintSettings settings) {
    final numbers = resolvePageNumbers(
      totalPages: pages.length,
      settings: settings,
    );
    return [for (final n in numbers) pages[n - 1]];
  }

  /// Validates syntax of a custom page range string for live UI feedback.
  /// Returns `null` if valid, or a concise human-readable hint if invalid.
  static String? validateCustomRangeSyntax(String input) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) {
      return 'Enter page numbers, e.g. 1-3, 5';
    }
    final tokenPattern = RegExp(r'^\d+(\s*-\s*\d+)?$');
    for (final rawPart in trimmed.split(',')) {
      final part = rawPart.trim();
      if (part.isEmpty) return 'Remove trailing or empty commas';
      if (!tokenPattern.hasMatch(part)) {
        return 'Invalid token "$part" — use format like 1-3, 5';
      }
      if (part.contains('-')) {
        final bounds = part.split('-');
        final a = int.tryParse(bounds[0].trim());
        final b = int.tryParse(bounds[1].trim());
        if (a == null || b == null || a < 1 || b < 1) {
          return 'Page numbers must be 1 or greater';
        }
      } else {
        final p = int.tryParse(part);
        if (p == null || p < 1) {
          return 'Page numbers must be 1 or greater';
        }
      }
    }
    return null;
  }

  /// Estimates the number of physical sheets of paper for [selectedPageCount]
  /// pages under [settings] (accounting for N-up, duplex, and copies).
  static int estimatePhysicalSheets({
    required int selectedPageCount,
    required PrintSettings settings,
  }) {
    if (selectedPageCount <= 0) return 0;
    final nUp = settings.pagesPerSheet.clamp(1, 4);
    final sidesPerCopy = (selectedPageCount + nUp - 1) ~/ nUp;
    final sheetsPerCopy = settings.duplex ? (sidesPerCopy + 1) ~/ 2 : sidesPerCopy;
    return sheetsPerCopy * settings.copies.clamp(1, 999);
  }
}
