/// Global settings for the whole print queue/batch.
/// PRODUCT DECISION: settings are GLOBAL to the batch, not per-file.
library;

enum PaperSize { a4, letter, legal, a5 }

enum PageLayout { portrait, landscape }

enum PageRangeMode { all, oddOnly, evenOnly, custom }

enum ScaleMode { actualSize, fitToPrintableArea, customPercent }

class PrintSettings {
  // --- Primary (always visible) ---
  int copies;
  PaperSize paperSize;
  PageLayout layout;
  PageRangeMode pageRangeMode;
  String customPageRange; // e.g. "1-5,8,11-13" — only used when pageRangeMode == custom
  bool duplex; // "Print on both sides" — DEFAULT OFF per product decision

  // --- Secondary ("More settings ▾") ---
  ScaleMode scaleMode;
  int customScalePercent; // only used when scaleMode == customPercent
  int pagesPerSheet;
  int dpi;
  String margins; // 'default' | 'none' | 'minimum' — keep as string enum-like for v1 simplicity

  PrintSettings({
    this.copies = 1,
    this.paperSize = PaperSize.a4,
    this.layout = PageLayout.portrait,
    this.pageRangeMode = PageRangeMode.all,
    this.customPageRange = '',
    this.duplex = false, // <-- locked product decision: single-sided by default
    this.scaleMode = ScaleMode.fitToPrintableArea,
    this.customScalePercent = 100,
    this.pagesPerSheet = 1,
    this.dpi = 600, // native resolution of the HP LaserJet 1320
    this.margins = 'default',
  });

  PrintSettings copyWith({
    int? copies,
    PaperSize? paperSize,
    PageLayout? layout,
    PageRangeMode? pageRangeMode,
    String? customPageRange,
    bool? duplex,
    ScaleMode? scaleMode,
    int? customScalePercent,
    int? pagesPerSheet,
    int? dpi,
    String? margins,
  }) {
    return PrintSettings(
      copies: copies ?? this.copies,
      paperSize: paperSize ?? this.paperSize,
      layout: layout ?? this.layout,
      pageRangeMode: pageRangeMode ?? this.pageRangeMode,
      customPageRange: customPageRange ?? this.customPageRange,
      duplex: duplex ?? this.duplex,
      scaleMode: scaleMode ?? this.scaleMode,
      customScalePercent: customScalePercent ?? this.customScalePercent,
      pagesPerSheet: pagesPerSheet ?? this.pagesPerSheet,
      dpi: dpi ?? this.dpi,
      margins: margins ?? this.margins,
    );
  }

  /// Physical page dimensions in points (1/72 inch) — used by the rasterizer
  /// to know the target canvas size before converting to PCL raster lines.
  (double widthPt, double heightPt) get pageDimensionsPt {
    final (w, h) = switch (paperSize) {
      PaperSize.a4 => (595.28, 841.89),
      PaperSize.letter => (612.0, 792.0),
      PaperSize.legal => (612.0, 1008.0),
      PaperSize.a5 => (419.53, 595.28),
    };
    return layout == PageLayout.portrait ? (w, h) : (h, w);
  }
}
