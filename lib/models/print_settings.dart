/// Global settings for the whole print queue/batch.
/// PRODUCT DECISION: settings are GLOBAL to the batch, not per-file.
library;

enum PaperSize { a4, letter, legal, a5 }

enum PageLayout { portrait, landscape }

enum PageRangeMode { all, oddOnly, evenOnly, custom }

enum ScaleMode {
  /// Fits 100% of the content inside the printable margins with zero cropping.
  fitToPrintableArea,

  /// Fills the entire printable area edge-to-edge (cleanly center-cropping any excess).
  fillPage,

  /// True 1:1 physical size (shrinks only if larger than the printable area).
  actualSize,

  /// User-controlled zoom percentage (25%–200%) relative to Fit.
  customPercent,
}

/// Duplex flip edge — only applied when [PrintSettings.duplex] is true.
enum DuplexBinding { longEdge, shortEdge }

/// Monochrome rasterization mode for the HP LaserJet 1320.
enum HalftoneMode {
  /// Floyd-Steinberg error-diffusion dithering (ideal for photos, PDFs, shaded UI).
  dithered,

  /// Clean high-contrast threshold (razor-sharp black text with zero gray speckle).
  crispText,
}

class PrintSettings {
  // --- Primary (always visible) ---
  int copies;
  PaperSize paperSize;
  PageLayout layout;
  PageRangeMode pageRangeMode;
  String customPageRange; // e.g. "1-5,8,11-13" — only used when pageRangeMode == custom
  bool duplex; // "Print on both sides" — DEFAULT OFF per product decision
  DuplexBinding duplexBinding;

  // --- Secondary ("More settings") ---
  ScaleMode scaleMode;
  int customScalePercent; // 25..200, used when scaleMode == customPercent
  int pagesPerSheet; // 1, 2, or 4
  int dpi; // 300 or 600 (600 native HP LaserJet 1320 default)
  String margins; // 'default' | 'none' | 'minimum'
  HalftoneMode halftoneMode;

  PrintSettings({
    this.copies = 1,
    this.paperSize = PaperSize.a4,
    this.layout = PageLayout.portrait,
    this.pageRangeMode = PageRangeMode.all,
    this.customPageRange = '',
    this.duplex = false, // <-- locked product decision: single-sided by default
    this.duplexBinding = DuplexBinding.longEdge,
    this.scaleMode = ScaleMode.fitToPrintableArea,
    this.customScalePercent = 100,
    this.pagesPerSheet = 1,
    this.dpi = 600, // native resolution of the HP LaserJet 1320
    this.margins = 'default',
    this.halftoneMode = HalftoneMode.dithered,
  });

  PrintSettings copyWith({
    int? copies,
    PaperSize? paperSize,
    PageLayout? layout,
    PageRangeMode? pageRangeMode,
    String? customPageRange,
    bool? duplex,
    DuplexBinding? duplexBinding,
    ScaleMode? scaleMode,
    int? customScalePercent,
    int? pagesPerSheet,
    int? dpi,
    String? margins,
    HalftoneMode? halftoneMode,
  }) {
    return PrintSettings(
      copies: copies ?? this.copies,
      paperSize: paperSize ?? this.paperSize,
      layout: layout ?? this.layout,
      pageRangeMode: pageRangeMode ?? this.pageRangeMode,
      customPageRange: customPageRange ?? this.customPageRange,
      duplex: duplex ?? this.duplex,
      duplexBinding: duplexBinding ?? this.duplexBinding,
      scaleMode: scaleMode ?? this.scaleMode,
      customScalePercent: customScalePercent ?? this.customScalePercent,
      pagesPerSheet: pagesPerSheet ?? this.pagesPerSheet,
      dpi: dpi ?? this.dpi,
      margins: margins ?? this.margins,
      halftoneMode: halftoneMode ?? this.halftoneMode,
    );
  }

  /// Physical page dimensions in points (1/72 inch).
  (double widthPt, double heightPt) get pageDimensionsPt {
    final (w, h) = switch (paperSize) {
      PaperSize.a4 => (595.28, 841.89),
      PaperSize.letter => (612.0, 792.0),
      PaperSize.legal => (612.0, 1008.0),
      PaperSize.a5 => (419.53, 595.28),
    };
    return layout == PageLayout.portrait ? (w, h) : (h, w);
  }

  /// Physical page dimensions in inches.
  (double widthIn, double heightIn) get pageDimensionsIn {
    final (wPt, hPt) = pageDimensionsPt;
    return (wPt / 72.0, hPt / 72.0);
  }

  /// Mechanical unprintable border on HP LaserJet 1320 (~4.2 mm ≈ 0.167").
  static const double hardwareUnprintableMarginIn = 1.0 / 6.0;

  /// Safe printable inset in inches on all 4 physical edges so content is
  /// never clipped by the laser engine's mechanical borders, even on "none".
  double get physicalMarginIn => switch (margins) {
        'none' => 0.18, // Right up to the HP LaserJet 1320 printable limit
        'minimum' => 0.25,
        _ => 0.50,
      };

  /// PCL 5e logical page pixel dimensions at [dpi].
  ///
  /// In HP PCL 5e, logical X=0 is already inset by [hardwareUnprintableMarginIn]
  /// (~1/6") from the physical left edge, while logical Y=0 (after `ESC &l0E`)
  /// starts at the physical top edge.
  (int widthPx, int heightPx) get logicalCanvasPx {
    final (wIn, hIn) = pageDimensionsIn;
    final physW = (wIn * dpi).round();
    final physH = (hIn * dpi).round();
    final hwX = (hardwareUnprintableMarginIn * dpi).round();
    final logicalW = (physW - hwX * 2).clamp(1, physW);
    return (logicalW, physH);
  }

  String get paperSizeLabel => switch (paperSize) {
        PaperSize.a4 => 'A4',
        PaperSize.letter => 'Letter',
        PaperSize.legal => 'Legal',
        PaperSize.a5 => 'A5',
      };

  String get scaleModeLabel => switch (scaleMode) {
        ScaleMode.fitToPrintableArea => 'Fit',
        ScaleMode.fillPage => 'Fill',
        ScaleMode.actualSize => 'Actual',
        ScaleMode.customPercent => '$customScalePercent%',
      };

  /// Compact one-line summary of key settings for UI chips.
  String get shortSummary {
    final parts = <String>[
      paperSizeLabel,
      layout == PageLayout.portrait ? 'Portrait' : 'Landscape',
      if (scaleMode != ScaleMode.fitToPrintableArea) scaleModeLabel,
      if (pagesPerSheet > 1) '$pagesPerSheet-up',
      if (duplex)
        duplexBinding == DuplexBinding.longEdge ? 'Duplex' : 'Duplex (Flip)',
      if (dpi != 600) '${dpi}dpi',
    ];
    return parts.join(' • ');
  }
}
