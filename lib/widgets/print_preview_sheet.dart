import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

import '../models/print_settings.dart';
import '../models/queued_file.dart';
import '../services/rasterizer_service.dart';
import 'neumorphic_ui.dart';

/// Full-screen interactive Print Preview modal showing the exact physical sheet
/// composition (paper size, orientation, margins, scaling, page range, and
/// N-up 2-up / 4-up) with pinch-to-zoom and a Laser B&W toggle.
class PrintPreviewSheet extends StatefulWidget {
  final QueuedFile file;
  final PrintSettings settings;

  const PrintPreviewSheet({
    super.key,
    required this.file,
    required this.settings,
  });

  static Future<void> show(
    BuildContext context, {
    required QueuedFile file,
    required PrintSettings settings,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PrintPreviewSheet(file: file, settings: settings),
    );
  }

  @override
  State<PrintPreviewSheet> createState() => _PrintPreviewSheetState();
}

class _PrintPreviewSheetState extends State<PrintPreviewSheet> {
  final _pageController = PageController();
  List<Uint8List>? _sheetPngs;
  String? _error;
  int _currentIndex = 0;
  bool _laserBwPreview = true;

  // Rec. 601 grayscale matrix to preview monochrome HP LaserJet 1320 output.
  static const ColorFilter _grayscaleFilter = ColorFilter.matrix(<double>[
    0.299, 0.587, 0.114, 0, 0,
    0.299, 0.587, 0.114, 0, 0,
    0.299, 0.587, 0.114, 0, 0,
    0,     0,     0,     1, 0,
  ]);

  @override
  void initState() {
    super.initState();
    _renderSheets();
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _renderSheets() async {
    try {
      final sheets = await RasterizerService.generatePrintPreviewSheets(
        filePath: widget.file.filePath,
        fileType: widget.file.fileType,
        settings: widget.settings,
        previewDpi: 140,
      );
      final encoded = [
        for (final s in sheets) Uint8List.fromList(img.encodePng(s)),
      ];
      if (!mounted) return;
      setState(() {
        _sheetPngs = encoded;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final sheetHeight = MediaQuery.of(context).size.height * 0.88;
    final sheets = _sheetPngs;

    return Container(
      height: sheetHeight,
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
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 16, 10),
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
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: Palette.ink,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        widget.settings.shortSummary,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Palette.inkMuted,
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
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    borderRadius: 20,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.contrast,
                          size: 16,
                          color: _laserBwPreview
                              ? Palette.purpleDark
                              : Palette.inkMuted,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          _laserBwPreview ? 'Laser B&W' : 'Color',
                          style: TextStyle(
                            fontSize: 12,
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
                const SizedBox(width: 8),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close, color: Palette.ink),
                ),
              ],
            ),
          ),
          Expanded(
            child: _error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.error_outline,
                            size: 48,
                            color: Palette.pinkDark,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            _error!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Palette.ink,
                              fontSize: 14,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : sheets == null
                    ? const Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CircularProgressIndicator(
                              color: Palette.purpleDark,
                              strokeWidth: 2.5,
                            ),
                            SizedBox(height: 14),
                            Text(
                              'Rendering print layout...',
                              style: TextStyle(color: Palette.inkMuted),
                            ),
                          ],
                        ),
                      )
                    : PageView.builder(
                        controller: _pageController,
                        itemCount: sheets.length,
                        onPageChanged: (i) => setState(() => _currentIndex = i),
                        itemBuilder: (context, index) {
                          Widget pageImg = Image.memory(
                            sheets[index],
                            fit: BoxFit.contain,
                          );
                          if (_laserBwPreview) {
                            pageImg = ColorFiltered(
                              colorFilter: _grayscaleFilter,
                              child: pageImg,
                            );
                          }
                          return Padding(
                            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                            child: InteractiveViewer(
                              minScale: 1.0,
                              maxScale: 4.0,
                              child: Center(
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(6),
                                    boxShadow: const [
                                      BoxShadow(
                                        color: Color(0x28000000),
                                        blurRadius: 16,
                                        offset: Offset(0, 6),
                                      ),
                                    ],
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: pageImg,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
          ),
          if (sheets != null)
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (sheets.length > 1)
                      IconButton(
                        onPressed: _currentIndex > 0
                            ? () => _pageController.previousPage(
                                  duration: const Duration(milliseconds: 220),
                                  curve: Curves.easeOut,
                                )
                            : null,
                        icon: const Icon(Icons.chevron_left),
                      ),
                    NeuContainer(
                      pressed: true,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      borderRadius: 20,
                      child: Text(
                        'Side ${_currentIndex + 1} of ${sheets.length}  •  Pinch to zoom',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Palette.ink,
                        ),
                      ),
                    ),
                    if (sheets.length > 1)
                      IconButton(
                        onPressed: _currentIndex < sheets.length - 1
                            ? () => _pageController.nextPage(
                                  duration: const Duration(milliseconds: 220),
                                  curve: Curves.easeOut,
                                )
                            : null,
                        icon: const Icon(Icons.chevron_right),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
