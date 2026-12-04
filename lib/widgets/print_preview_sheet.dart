import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../models/print_settings.dart';
import '../models/queued_file.dart';
import '../services/rasterizer_service.dart';
import '../utils/page_range_parser.dart';
import 'neumorphic_ui.dart';

/// Instant, GPU-accelerated interactive Print Preview studio.
///
/// Opens in milliseconds via [RasterizerService.openPreviewDocument] (native
/// Flutter image/SVG decoding and on-demand pdfium pages — zero pure-Dart
/// image re-encoding!) and lets the user adjust Orientation, Fit/Fill/Zoom %,
/// Margins, N-up (1/2/4-up), Paper Size, Print Tone, Copies, and Laser B&W
/// live at 60 FPS before tapping Print Now.
class PrintPreviewSheet extends StatefulWidget {
  final QueuedFile file;
  final PrintSettings initialSettings;
  final ValueChanged<PrintSettings> onSettingsChanged;
  final VoidCallback? onPrintNow;

  const PrintPreviewSheet({
    super.key,
    required this.file,
    required this.initialSettings,
    required this.onSettingsChanged,
    this.onPrintNow,
  });

  static Future<void> show(
    BuildContext context, {
    required QueuedFile file,
    required PrintSettings settings,
    required ValueChanged<PrintSettings> onSettingsChanged,
    VoidCallback? onPrintNow,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PrintPreviewSheet(
        file: file,
        initialSettings: settings,
        onSettingsChanged: onSettingsChanged,
        onPrintNow: onPrintNow,
      ),
    );
  }

  @override
  State<PrintPreviewSheet> createState() => _PrintPreviewSheetState();
}

class _PrintPreviewSheetState extends State<PrintPreviewSheet> {
  final _pageController = PageController();
  late PrintSettings _settings;
  PreviewDocument? _doc;
  String? _error;
  bool _loadingDoc = true;
  int _currentSideIndex = 0;
  bool _laserBwPreview = true;

  // Rec. 601 grayscale preview filter (Photo Dither mode).
  static const ColorFilter _grayscaleFilter = ColorFilter.matrix(<double>[
    0.299, 0.587, 0.114, 0, 0,
    0.299, 0.587, 0.114, 0, 0,
    0.299, 0.587, 0.114, 0, 0,
    0,     0,     0,     1, 0,
  ]);

  // Higher-contrast monochrome preview filter (Crisp Text mode).
  static const ColorFilter _crispTextFilter = ColorFilter.matrix(<double>[
    0.48, 0.94, 0.18, 0, -76,
    0.48, 0.94, 0.18, 0, -76,
    0.48, 0.94, 0.18, 0, -76,
    0,    0,    0,    1,   0,
  ]);

  @override
  void initState() {
    super.initState();
    _settings = widget.initialSettings;
    _openDocument();
  }

  @override
  void dispose() {
    _doc?.dispose();
    _pageController.dispose();
    super.dispose();
  }

  bool get _needsRepaginationOnLayoutChange {
    final ft = widget.file.fileType;
    return ft.isPlainText || ft.isCsv || ft.isMarkdown;
  }

  Future<void> _openDocument() async {
    final oldDoc = _doc;
    setState(() {
      _loadingDoc = true;
      _error = null;
    });
    await oldDoc?.dispose();

    try {
      final doc = await RasterizerService.openPreviewDocument(
        filePath: widget.file.filePath,
        fileType: widget.file.fileType,
        settings: _settings,
      );
      if (!mounted) {
        await doc.dispose();
        return;
      }
      setState(() {
        _doc = doc;
        _loadingDoc = false;
        _currentSideIndex = 0;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loadingDoc = false;
      });
    }
  }

  void _updateSettings(PrintSettings next) {
    final layoutGeometryChanged = next.paperSize != _settings.paperSize ||
        next.layout != _settings.layout;

    setState(() {
      _settings = next;
    });
    widget.onSettingsChanged(next);

    // Clamp current side index if N-up or page range reduced sheet count.
    final sides = _sheetGroups.length;
    if (sides > 0 && _currentSideIndex >= sides) {
      _currentSideIndex = sides - 1;
      if (_pageController.hasClients) {
        _pageController.jumpToPage(_currentSideIndex);
      }
    }

    // Reflowable docs (Text/CSV/Markdown) re-paginate cleanly if paper/orientation changed.
    if (layoutGeometryChanged && _needsRepaginationOnLayoutChange) {
      _openDocument();
    }
  }

  List<List<int>> get _sheetGroups {
    final total = _doc?.totalPages ?? 0;
    if (total <= 0) return const [];
    final selected = PageRangeParser.resolvePageNumbers(
      totalPages: total,
      settings: _settings,
    );
    if (selected.isEmpty) return const [];
    final nUp = _settings.pagesPerSheet.clamp(1, 4);
    final groups = <List<int>>[];
    for (var i = 0; i < selected.length; i += nUp) {
      groups.add(selected.sublist(i, (i + nUp).clamp(0, selected.length)));
    }
    return groups;
  }

  void _cyclePaperSize() {
    const values = PaperSize.values;
    final next = values[(_settings.paperSize.index + 1) % values.length];
    _updateSettings(_settings.copyWith(paperSize: next));
  }

  @override
  Widget build(BuildContext context) {
    final screenH = MediaQuery.of(context).size.height;
    final groups = _sheetGroups;

    return Container(
      height: screenH * 0.92,
      decoration: const BoxDecoration(
        color: kNeuBackground,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: Column(
        children: [
          const SizedBox(height: 10),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.black26,
              borderRadius: BorderRadius.circular(2),
            ),
          ),

          // --- Top Bar ---
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 12, 6),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.file.fileName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.bold,
                          color: Palette.ink,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        groups.isEmpty
                            ? _settings.shortSummary
                            : '${groups.length} ${groups.length == 1 ? 'side' : 'sides'}  •  ${_settings.shortSummary}',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: Palette.inkMuted,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
                GestureDetector(
                  onTap: () =>
                      setState(() => _laserBwPreview = !_laserBwPreview),
                  child: NeuContainer(
                    pressed: _laserBwPreview,
                    color: _laserBwPreview ? Palette.purple : kNeuBackground,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                    borderRadius: 18,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.contrast,
                          size: 15,
                          color: _laserBwPreview
                              ? Palette.purpleDark
                              : Palette.inkMuted,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          _laserBwPreview ? 'Laser B&W' : 'Color',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.bold,
                            color: _laserBwPreview
                                ? Palette.purpleDark
                                : Palette.inkMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close, color: Palette.ink),
                ),
              ],
            ),
          ),

          // --- Live GPU Paper Preview Viewport ---
          Expanded(
            child: _buildViewport(groups),
          ),

          // --- Page Pager (multi-side documents only) ---
          if (groups.length > 1)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: _currentSideIndex > 0
                        ? () => _pageController.previousPage(
                              duration: const Duration(milliseconds: 200),
                              curve: Curves.easeOut,
                            )
                        : null,
                    icon: const Icon(Icons.chevron_left),
                  ),
                  NeuContainer(
                    pressed: true,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
                    borderRadius: 16,
                    child: Text(
                      'Side ${_currentSideIndex + 1} of ${groups.length}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: Palette.ink,
                      ),
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: _currentSideIndex < groups.length - 1
                        ? () => _pageController.nextPage(
                              duration: const Duration(milliseconds: 200),
                              curve: Curves.easeOut,
                            )
                        : null,
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
            ),

          // --- Live Interactive Controls Deck ---
          Container(
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.55),
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(22)),
              border: const Border(
                top: BorderSide(color: Color(0x18000000), width: 1),
              ),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Zoom Slider when Custom % is active
                    if (_settings.scaleMode == ScaleMode.customPercent)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(
                          children: [
                            const Text(
                              'Zoom',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: Palette.inkMuted,
                              ),
                            ),
                            Expanded(
                              child: Slider(
                                value: _settings.customScalePercent
                                    .clamp(25, 200)
                                    .toDouble(),
                                min: 25,
                                max: 200,
                                divisions: 35,
                                activeColor: Palette.purpleDark,
                                onChanged: (v) => _updateSettings(
                                  _settings.copyWith(
                                    customScalePercent: v.round(),
                                  ),
                                ),
                              ),
                            ),
                            SizedBox(
                              width: 42,
                              child: Text(
                                '${_settings.customScalePercent}%',
                                textAlign: TextAlign.right,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.bold,
                                  color: Palette.purpleDark,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),

                    // Row 1: Orientation + Scale Mode (Fit / Fill / Actual / Zoom %)
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _QuickToggleChip(
                            icon: _settings.layout == PageLayout.portrait
                                ? Icons.crop_portrait
                                : Icons.crop_landscape,
                            label: _settings.layout == PageLayout.portrait
                                ? 'Portrait'
                                : 'Landscape',
                            selected: true,
                            accentBg: Palette.blue,
                            accentFg: Palette.blueDark,
                            onTap: () => _updateSettings(
                              _settings.copyWith(
                                layout: _settings.layout == PageLayout.portrait
                                    ? PageLayout.landscape
                                    : PageLayout.portrait,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          _SegmentedMiniBar<ScaleMode>(
                            value: _settings.scaleMode,
                            items: const {
                              ScaleMode.fitToPrintableArea: 'Fit',
                              ScaleMode.fillPage: 'Fill',
                              ScaleMode.actualSize: 'Actual',
                              ScaleMode.customPercent: 'Zoom %',
                            },
                            onChanged: (m) =>
                                _updateSettings(_settings.copyWith(scaleMode: m)),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 8),

                    // Row 2: Margins + N-up + Paper Size + Tone
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _SegmentedMiniBar<String>(
                            value: _settings.margins,
                            items: const {
                              'none': 'Edge',
                              'minimum': 'Narrow',
                              'default': 'Normal',
                            },
                            onChanged: (m) =>
                                _updateSettings(_settings.copyWith(margins: m)),
                          ),
                          const SizedBox(width: 8),
                          _SegmentedMiniBar<int>(
                            value: _settings.pagesPerSheet,
                            items: const {1: '1-up', 2: '2-up', 4: '4-up'},
                            onChanged: (n) => _updateSettings(
                              _settings.copyWith(pagesPerSheet: n),
                            ),
                          ),
                          const SizedBox(width: 8),
                          _QuickToggleChip(
                            icon: Icons.aspect_ratio,
                            label: _settings.paperSizeLabel,
                            selected: false,
                            accentBg: Palette.yellow,
                            accentFg: Palette.yellowDark,
                            onTap: _cyclePaperSize,
                          ),
                          const SizedBox(width: 8),
                          _QuickToggleChip(
                            icon: _settings.halftoneMode == HalftoneMode.crispText
                                ? Icons.text_fields
                                : Icons.gradient,
                            label: _settings.halftoneMode == HalftoneMode.crispText
                                ? 'Crisp'
                                : 'Dither',
                            selected:
                                _settings.halftoneMode == HalftoneMode.crispText,
                            accentBg: Palette.green,
                            accentFg: Palette.greenDark,
                            onTap: () => _updateSettings(
                              _settings.copyWith(
                                halftoneMode: _settings.halftoneMode ==
                                        HalftoneMode.dithered
                                    ? HalftoneMode.crispText
                                    : HalftoneMode.dithered,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 12),

                    // Row 3: Quick Copies + Print Now / Done
                    Row(
                      children: [
                        NeuContainer(
                          pressed: true,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 4,
                          ),
                          borderRadius: 14,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              InkWell(
                                borderRadius: BorderRadius.circular(10),
                                onTap: _settings.copies > 1
                                    ? () => _updateSettings(
                                          _settings.copyWith(
                                            copies: _settings.copies - 1,
                                          ),
                                        )
                                    : null,
                                child: Padding(
                                  padding: const EdgeInsets.all(6),
                                  child: Icon(
                                    Icons.remove,
                                    size: 16,
                                    color: _settings.copies > 1
                                        ? Palette.purpleDark
                                        : Colors.grey,
                                  ),
                                ),
                              ),
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 6),
                                child: Text(
                                  '${_settings.copies}×',
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.bold,
                                    color: Palette.ink,
                                  ),
                                ),
                              ),
                              InkWell(
                                borderRadius: BorderRadius.circular(10),
                                onTap: _settings.copies < 99
                                    ? () => _updateSettings(
                                          _settings.copyWith(
                                            copies: _settings.copies + 1,
                                          ),
                                        )
                                    : null,
                                child: const Padding(
                                  padding: EdgeInsets.all(6),
                                  child: Icon(
                                    Icons.add,
                                    size: 16,
                                    color: Palette.purpleDark,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: NeuButton(
                            onPressed: () {
                              Navigator.of(context).pop();
                              widget.onPrintNow?.call();
                            },
                            color: Palette.purple,
                            padding: const EdgeInsets.symmetric(
                              vertical: 13,
                              horizontal: 16,
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  widget.onPrintNow != null
                                      ? Icons.print
                                      : Icons.check,
                                  size: 18,
                                  color: Palette.purpleDark,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  widget.onPrintNow != null
                                      ? 'Print Now'
                                      : 'Apply Settings',
                                  style: const TextStyle(
                                    fontSize: 14.5,
                                    color: Palette.purpleDark,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildViewport(List<List<int>> groups) {
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 44, color: Palette.pinkDark),
              const SizedBox(height: 10),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Palette.ink, fontSize: 13.5),
              ),
            ],
          ),
        ),
      );
    }

    if (_loadingDoc || _doc == null) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(
              color: Palette.purpleDark,
              strokeWidth: 2.4,
            ),
            SizedBox(height: 12),
            Text(
              'Opening preview...',
              style: TextStyle(color: Palette.inkMuted, fontSize: 13),
            ),
          ],
        ),
      );
    }

    if (groups.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.filter_none, size: 42, color: Palette.inkMuted),
              const SizedBox(height: 10),
              Text(
                'No pages match your current page range (${_doc!.totalPages} total).',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Palette.ink, fontSize: 13.5),
              ),
            ],
          ),
        ),
      );
    }

    final colorFilter = !_laserBwPreview
        ? null
        : (_settings.halftoneMode == HalftoneMode.crispText
            ? _crispTextFilter
            : _grayscaleFilter);

    return PageView.builder(
      controller: _pageController,
      itemCount: groups.length,
      onPageChanged: (i) => setState(() => _currentSideIndex = i),
      itemBuilder: (context, sideIndex) {
        final pageNumbers = groups[sideIndex];
        Widget sheet = _LivePaperSheet(
          doc: _doc!,
          pageNumbers: pageNumbers,
          settings: _settings,
        );
        if (colorFilter != null) {
          sheet = ColorFiltered(colorFilter: colorFilter, child: sheet);
        }
        return Padding(
          padding: const EdgeInsets.fromLTRB(18, 6, 18, 10),
          child: InteractiveViewer(
            minScale: 1.0,
            maxScale: 4.0,
            child: Center(child: sheet),
          ),
        );
      },
    );
  }
}

/// Renders an exact-proportion physical sheet (A4/Letter/Legal/A5, Portrait or
/// Landscape) with true physical margins, subtle printable-area frame,
/// Fit/Fill/Actual/Custom % scaling, and 1-up / 2-up / 4-up composition at
/// 60 FPS directly on Flutter's GPU!
class _LivePaperSheet extends StatelessWidget {
  final PreviewDocument doc;
  final List<int> pageNumbers;
  final PrintSettings settings;

  const _LivePaperSheet({
    required this.doc,
    required this.pageNumbers,
    required this.settings,
  });

  @override
  Widget build(BuildContext context) {
    final (pageWIn, pageHIn) = settings.pageDimensionsIn;
    final paperAspect = pageWIn / pageHIn;
    final marginIn = settings.physicalMarginIn;

    return AspectRatio(
      aspectRatio: paperAspect,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final sheetW = constraints.maxWidth;
          final sheetH = constraints.maxHeight;
          final padX = (marginIn / pageWIn) * sheetW;
          final padY = (marginIn / pageHIn) * sheetH;

          return Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(4),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x28000000),
                  blurRadius: 16,
                  offset: Offset(0, 6),
                ),
              ],
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: padX, vertical: padY),
              child: Container(
                // Subtle hairline guide showing exact printable bounds.
                decoration: BoxDecoration(
                  border: Border.all(
                    color: const Color(0x18000000),
                    width: 0.75,
                  ),
                ),
                clipBehavior: Clip.hardEdge,
                child: _buildNUpContent(sheetW, sheetH),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildNUpContent(double sheetW, double sheetH) {
    final nUp = settings.pagesPerSheet.clamp(1, 4);
    final gutter = (sheetW * 0.018).clamp(4.0, 12.0);

    if (nUp <= 1 || pageNumbers.length == 1 && nUp == 1) {
      return _LivePageTile(
        doc: doc,
        pageNumber: pageNumbers.first,
        settings: settings,
        isSinglePage: true,
      );
    }

    if (nUp == 2) {
      final isPortraitSheet = settings.layout == PageLayout.portrait;
      if (isPortraitSheet) {
        return Column(
          children: [
            Expanded(
              child: _LivePageTile(
                doc: doc,
                pageNumber: pageNumbers[0],
                settings: settings,
                isSinglePage: false,
              ),
            ),
            SizedBox(height: gutter),
            Expanded(
              child: pageNumbers.length > 1
                  ? _LivePageTile(
                      doc: doc,
                      pageNumber: pageNumbers[1],
                      settings: settings,
                      isSinglePage: false,
                    )
                  : const SizedBox.expand(),
            ),
          ],
        );
      } else {
        return Row(
          children: [
            Expanded(
              child: _LivePageTile(
                doc: doc,
                pageNumber: pageNumbers[0],
                settings: settings,
                isSinglePage: false,
              ),
            ),
            SizedBox(width: gutter),
            Expanded(
              child: pageNumbers.length > 1
                  ? _LivePageTile(
                      doc: doc,
                      pageNumber: pageNumbers[1],
                      settings: settings,
                      isSinglePage: false,
                    )
                  : const SizedBox.expand(),
            ),
          ],
        );
      }
    }

    // 4-up: 2x2 grid
    Widget cellAt(int idx) {
      if (idx >= pageNumbers.length) return const SizedBox.expand();
      return _LivePageTile(
        doc: doc,
        pageNumber: pageNumbers[idx],
        settings: settings,
        isSinglePage: false,
      );
    }

    return Column(
      children: [
        Expanded(
          child: Row(
            children: [
              Expanded(child: cellAt(0)),
              SizedBox(width: gutter),
              Expanded(child: cellAt(1)),
            ],
          ),
        ),
        SizedBox(height: gutter),
        Expanded(
          child: Row(
            children: [
              Expanded(child: cellAt(2)),
              SizedBox(width: gutter),
              Expanded(child: cellAt(3)),
            ],
          ),
        ),
      ],
    );
  }
}

class _LivePageTile extends StatelessWidget {
  final PreviewDocument doc;
  final int pageNumber;
  final PrintSettings settings;
  final bool isSinglePage;

  const _LivePageTile({
    required this.doc,
    required this.pageNumber,
    required this.settings,
    required this.isSinglePage,
  });

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<PreviewPageData>(
      future: doc.getPage(pageNumber),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Center(
            child: Icon(Icons.broken_image, color: Colors.black26, size: 32),
          );
        }
        final data = snapshot.data;
        if (data == null) {
          return const Center(
            child: SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Palette.purpleDark,
              ),
            ),
          );
        }

        final BoxFit fit = settings.scaleMode == ScaleMode.fillPage
            ? BoxFit.cover
            : BoxFit.contain;

        Widget visual = switch (data) {
          PreviewImageFileData(filePath: final p) => Image.file(
              File(p),
              fit: fit,
              cacheWidth: 1200,
              gaplessPlayback: true,
              width: double.infinity,
              height: double.infinity,
            ),
          PreviewSvgFileData(filePath: final p) => SvgPicture.file(
              File(p),
              fit: fit,
              width: double.infinity,
              height: double.infinity,
            ),
          PreviewPngBytesData(pngBytes: final bytes) => Image.memory(
              bytes,
              fit: fit,
              gaplessPlayback: true,
              width: double.infinity,
              height: double.infinity,
            ),
        };

        if (isSinglePage && settings.scaleMode == ScaleMode.customPercent) {
          final scale = settings.customScalePercent.clamp(25, 200) / 100.0;
          visual = ClipRect(
            child: Transform.scale(
              scale: scale,
              child: visual,
            ),
          );
        }

        return SizedBox.expand(child: visual);
      },
    );
  }
}

class _QuickToggleChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final Color accentBg;
  final Color accentFg;
  final VoidCallback onTap;

  const _QuickToggleChip({
    required this.icon,
    required this.label,
    required this.selected,
    required this.accentBg,
    required this.accentFg,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? accentBg : kNeuBackground,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected
                ? accentFg.withValues(alpha: 0.25)
                : const Color(0x18000000),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 15,
              color: selected ? accentFg : Palette.inkMuted,
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: selected ? accentFg : Palette.ink,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SegmentedMiniBar<T> extends StatelessWidget {
  final T value;
  final Map<T, String> items;
  final ValueChanged<T> onChanged;

  const _SegmentedMiniBar({
    required this.value,
    required this.items,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: kNeuBackground,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0x16000000)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final entry in items.entries)
            GestureDetector(
              onTap: () => onChanged(entry.key),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: value == entry.key
                      ? Palette.purple
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Text(
                  entry.value,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.bold,
                    color: value == entry.key
                        ? Palette.purpleDark
                        : Palette.inkMuted,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
