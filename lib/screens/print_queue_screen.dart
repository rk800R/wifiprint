import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../models/print_settings.dart';
import '../models/queued_file.dart';
import '../services/file_validator_service.dart';
import '../services/print_job_orchestrator.dart';
import '../services/printer_settings_service.dart';
import '../services/printer_socket_service.dart';
import '../services/rasterizer_service.dart';
import '../services/shared_intent_bus.dart';
import '../utils/page_range_parser.dart';
import '../widgets/neumorphic_ui.dart';
import '../widgets/print_preview_sheet.dart';
import '../widgets/queued_file_card.dart';
import '../widgets/settings_panel.dart';
import 'printer_settings_screen.dart';

class PrintQueueScreen extends StatefulWidget {
  final List<String> initialFilePaths;
  const PrintQueueScreen({super.key, required this.initialFilePaths});

  @override
  State<PrintQueueScreen> createState() => _PrintQueueScreenState();
}

class _PrintQueueScreenState extends State<PrintQueueScreen> {
  final List<QueuedFile> _queue = [];
  PrintSettings _settings = PrintSettings();
  final _pageController = PageController(viewportFraction: 0.86);
  int _currentCarouselIndex = 0;

  bool _isPrinting = false;
  PrintCancellationToken? _cancelToken;
  String? _activePrintFileName;
  String _activePrintDetail = '';
  double _activePrintProgress = 0.0;
  bool? _printerOnline;
  String _printerAddress = '';

  @override
  void initState() {
    super.initState();
    SharedIntentBus.registerActiveQueueHandler(_handleIncomingSharedPaths);
    _loadDefaultsAndProbe();
    // Defer initial file validation/dialogs until after the first frame so
    // showDialog() is never called synchronously during initState().
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _addFilePaths(widget.initialFilePaths);
    });
  }

  @override
  void dispose() {
    SharedIntentBus.unregisterActiveQueueHandler(_handleIncomingSharedPaths);
    _cancelToken?.cancel();
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _loadDefaultsAndProbe() async {
    try {
      final defaults = await PrinterSettingsService.loadDefaultPrintSettings();
      if (mounted) {
        setState(() => _settings = defaults);
      }
    } catch (_) {
      // Fall back cleanly to built-in PrintSettings defaults.
    }
    await _refreshPrinterStatus();
  }

  Future<void> _refreshPrinterStatus() async {
    try {
      final addr = await PrinterSettingsService.getPrinterAddress();
      if (mounted) {
        setState(() => _printerAddress = '${addr.ip}:${addr.port}');
      }
      final probe = await PrinterSocketService.probePrinter(
        printerIp: addr.ip,
        printerPort: addr.port,
      );
      if (mounted) {
        setState(() => _printerOnline = probe.reachable);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _printerOnline = false);
      }
    }
  }

  void _handleIncomingSharedPaths(List<String> paths) {
    if (!mounted || _isPrinting) return;
    _addFilePaths(paths);
  }

  void _addFilePaths(List<String> paths) {
    if (paths.isEmpty) return;

    final batch = FileValidatorService.validateBatch(paths);
    final addedFiles = <QueuedFile>[];

    for (final path in batch.acceptedPaths) {
      final result = FileValidatorService.validate(path);
      if (result is FileValidationAccepted) {
        final needsThumbProbe =
            !result.fileType.isDirectImage && !result.fileType.isSvg;
        final qf = QueuedFile(
          id: const Uuid().v4(),
          filePath: path,
          fileName: FileValidatorService.extractFileName(path),
          fileType: result.fileType,
          totalPageCount: needsThumbProbe ? null : 1,
          isLoadingPreview: needsThumbProbe,
        );
        addedFiles.add(qf);
      }
    }

    if (addedFiles.isNotEmpty) {
      setState(() {
        _queue.addAll(addedFiles);
      });
      for (final file in addedFiles) {
        if (file.isLoadingPreview) {
          _loadPreviewFor(file);
        }
      }
    }

    if (batch.rejectionMessages.isNotEmpty) {
      _showRejectionDialog(batch.rejectionMessages);
    }
  }

  Future<void> _loadPreviewFor(QueuedFile file) async {
    try {
      final preview = await RasterizerService.generateQuickPreview(
        fileId: file.id,
        filePath: file.filePath,
        fileType: file.fileType,
        settings: _settings,
      );
      if (!mounted) return;
      setState(() {
        file.totalPageCount = preview.totalPages;
        file.previewPath = preview.firstPagePreviewPath;
        file.isLoadingPreview = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        file.isLoadingPreview = false;
      });
    }
  }

  Future<void> _onAddPressed() async {
    if (_isPrinting) return;
    final result = await FilePicker.platform.pickFiles(allowMultiple: true);
    if (result == null || !mounted) return;
    final paths = result.files
        .map((f) => f.path)
        .whereType<String>()
        .toList();
    _addFilePaths(paths);
  }

  void _showRejectionDialog(List<String> reasons) {
    final title = reasons.length == 1
        ? "Can't add this file"
        : "Can't add ${reasons.length} files";

    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: kNeuBackground,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            const Icon(Icons.block, color: Palette.pinkDark),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                  color: Palette.ink,
                ),
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < reasons.length; i++) ...[
                if (i > 0) const Divider(height: 16),
                Text(
                  reasons[i],
                  style: const TextStyle(color: Palette.ink, height: 1.4),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text(
              'Got it',
              style: TextStyle(
                color: Palette.purpleDark,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _removeFile(String id) {
    if (_isPrinting) return;
    setState(() {
      _queue.removeWhere((f) => f.id == id);
      if (_currentCarouselIndex > _queue.length) {
        _currentCarouselIndex = _queue.length;
      }
    });
  }

  Future<void> _saveCurrentDefaults() async {
    await PrinterSettingsService.saveDefaultPrintSettings(_settings);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        backgroundColor: Palette.green,
        behavior: SnackBarBehavior.floating,
        content: Text(
          'Saved paper size, quality, tone & margins as your defaults',
          style: TextStyle(
            color: Palette.greenDark,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }

  Future<void> _startPrinting({bool onlyRetryFailed = false}) async {
    if (_queue.isEmpty || _isPrinting) return;

    // Validate custom page range syntax before sending anything.
    if (_settings.pageRangeMode == PageRangeMode.custom) {
      final err = PageRangeParser.validateCustomRangeSyntax(
        _settings.customPageRange,
      );
      if (err != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Palette.pink,
            behavior: SnackBarBehavior.floating,
            content: Text(
              err,
              style: const TextStyle(
                color: Palette.pinkDark,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        );
        return;
      }
    }

    final token = PrintCancellationToken();
    setState(() {
      _isPrinting = true;
      _cancelToken = token;
      _activePrintFileName = _queue.first.fileName;
      _activePrintDetail = 'Connecting to printer...';
      _activePrintProgress = 0.02;
      for (final f in _queue) {
        if (!onlyRetryFailed || f.status != QueuedFileStatus.ready) {
          f.status = QueuedFileStatus.pending;
          f.progress = 0.0;
          f.statusDetail = null;
          f.errorMessage = null;
        }
      }
    });

    final summary = await PrintJobOrchestrator.runQueue(
      queue: _queue,
      settings: _settings,
      cancellationToken: token,
      onlyRetryFailed: onlyRetryFailed,
      onUpdate: (update) {
        if (!mounted) return;
        final fileIdx = _queue.indexWhere((f) => f.id == update.file.id);
        if (fileIdx >= 0 &&
            fileIdx != _currentCarouselIndex &&
            update.stage == PrintPipelineStage.rasterizing &&
            _pageController.hasClients) {
          _pageController.animateToPage(
            fileIdx,
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOut,
          );
        }
        setState(() {
          update.file.status = switch (update.stage) {
            PrintPipelineStage.rasterizing => QueuedFileStatus.rasterizing,
            PrintPipelineStage.encoding => QueuedFileStatus.encoding,
            PrintPipelineStage.sending => QueuedFileStatus.sending,
            PrintPipelineStage.done => QueuedFileStatus.ready,
            PrintPipelineStage.failed => QueuedFileStatus.failed,
          };
          update.file.progress = update.progress;
          update.file.statusDetail = update.detail;
          update.file.errorMessage = update.errorMessage;
          _activePrintFileName = update.file.fileName;
          _activePrintDetail = update.detail ?? update.errorMessage ?? 'Working...';
          _activePrintProgress = update.progress;
        });
      },
    );

    if (!mounted) return;
    setState(() {
      _isPrinting = false;
      _cancelToken = null;
      _activePrintFileName = null;
      _activePrintDetail = '';
      _activePrintProgress = 0.0;
    });

    _showBatchSummarySnackBar(summary);
  }

  void _showBatchSummarySnackBar(PrintBatchSummary summary) {
    final Color bg;
    final Color fg;
    final String text;

    if (summary.cancelled) {
      bg = Palette.yellow;
      fg = Palette.yellowDark;
      text = summary.succeeded > 0
          ? 'Cancelled after printing ${summary.succeeded} file${summary.succeeded == 1 ? '' : 's'}.'
          : 'Print job cancelled.';
    } else if (summary.failed == 0 && summary.succeeded > 0) {
      bg = Palette.green;
      fg = Palette.greenDark;
      text =
          'Sent ${summary.succeeded} file${summary.succeeded == 1 ? '' : 's'} to the printer!';
    } else if (summary.succeeded > 0 && summary.failed > 0) {
      bg = Palette.yellow;
      fg = Palette.yellowDark;
      text =
          'Printed ${summary.succeeded}, failed ${summary.failed}. Swipe to inspect or retry.';
    } else {
      bg = Palette.pink;
      fg = Palette.pinkDark;
      text = 'Print failed — see card details or check printer connection.';
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: bg,
        behavior: SnackBarBehavior.floating,
        content: Text(
          text,
          style: TextStyle(color: fg, fontWeight: FontWeight.bold),
        ),
      ),
    );
  }

  ({int totalSelectedPages, int totalSheets}) _estimateJobTotals() {
    var totalSelected = 0;
    var totalSheets = 0;
    for (final f in _queue) {
      final totalPages = f.pageCount;
      if (totalPages <= 0) continue;
      final selected = PageRangeParser.resolvePageNumbers(
        totalPages: totalPages,
        settings: _settings,
      ).length;
      totalSelected += selected;
      totalSheets += PageRangeParser.estimatePhysicalSheets(
        selectedPageCount: selected,
        settings: _settings,
      );
    }
    return (totalSelectedPages: totalSelected, totalSheets: totalSheets);
  }

  @override
  Widget build(BuildContext context) {
    final failedCount =
        _queue.where((f) => f.status == QueuedFileStatus.failed).length;
    final readyCount =
        _queue.where((f) => f.status == QueuedFileStatus.ready).length;
    final estimates = _estimateJobTotals();

    return Scaffold(
      backgroundColor: kNeuBackground,
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Print Queue',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
            ),
            if (_printerAddress.isNotEmpty)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.circle,
                    size: 8,
                    color: _printerOnline == true
                        ? Palette.greenDark
                        : (_printerOnline == false
                            ? Palette.pinkDark
                            : Palette.inkMuted),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    _printerOnline == true
                        ? '$_printerAddress • Online'
                        : (_printerOnline == false
                            ? '$_printerAddress • Offline'
                            : _printerAddress),
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: Palette.inkMuted,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
          ],
        ),
        backgroundColor: kNeuBackground,
        elevation: 0,
        actions: [
          if (!_isPrinting)
            IconButton(
              tooltip: 'Printer settings',
              icon: const Icon(Icons.settings_outlined, color: Palette.purpleDark),
              onPressed: () async {
                final changed = await Navigator.of(context).push<bool>(
                  MaterialPageRoute(
                    builder: (_) => const PrinterSettingsScreen(),
                  ),
                );
                if (changed == true) {
                  _refreshPrinterStatus();
                }
              },
            ),
          const SizedBox(width: 6),
        ],
      ),
      body: Column(
        children: [
          // --- File Carousel ---
          Expanded(
            flex: 3,
            child: Column(
              children: [
                Expanded(
                  child: PageView.builder(
                    controller: _pageController,
                    itemCount: _queue.length + 1,
                    onPageChanged: (i) =>
                        setState(() => _currentCarouselIndex = i),
                    itemBuilder: (context, index) {
                      if (index == _queue.length) {
                        return _AddFileCard(
                          onTap: _isPrinting ? null : _onAddPressed,
                        );
                      }
                      final file = _queue[index];
                      return QueuedFileCard(
                        file: file,
                        isLocked: _isPrinting,
                        onRemove: () => _removeFile(file.id),
                        onTapPreview: () => PrintPreviewSheet.show(
                          context,
                          file: file,
                          settings: _settings,
                          onSettingsChanged: (updated) {
                            if (mounted) setState(() => _settings = updated);
                          },
                          onPrintNow: _startPrinting,
                        ),
                      );
                    },
                  ),
                ),
                // Carousel page dots
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var i = 0; i <= _queue.length; i++)
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          margin: const EdgeInsets.symmetric(horizontal: 3.5),
                          width: _currentCarouselIndex == i ? 18 : 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: i == _queue.length
                                ? (_currentCarouselIndex == i
                                    ? Palette.blueDark
                                    : Palette.blue)
                                : (_currentCarouselIndex == i
                                    ? Palette.purpleDark
                                    : Colors.black26),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // --- Global Print Settings ---
          Expanded(
            flex: 4,
            child: SettingsPanel(
              settings: _settings,
              isLocked: _isPrinting,
              onChanged: (updated) => setState(() => _settings = updated),
              onSaveDefaults: _saveCurrentDefaults,
            ),
          ),

          // --- Bottom Live Summary + Action Bar ---
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_queue.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(
                        estimates.totalSheets > 0
                            ? '${_queue.length} ${_queue.length == 1 ? 'file' : 'files'}  •  '
                                '${estimates.totalSelectedPages} ${estimates.totalSelectedPages == 1 ? 'page' : 'pages'}  →  '
                                '${estimates.totalSheets} ${estimates.totalSheets == 1 ? 'sheet' : 'sheets'}  •  '
                                '${_settings.shortSummary}'
                            : '${_queue.length} ${_queue.length == 1 ? 'file' : 'files'}  •  ${_settings.shortSummary}',
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Palette.inkMuted,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  if (_isPrinting) ...[
                    // Live always-visible printing progress strip (never looks stuck!)
                    NeuContainer(
                      pressed: true,
                      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                      borderRadius: 14,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Palette.purpleDark,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _activePrintDetail.isNotEmpty
                                      ? _activePrintDetail
                                      : 'Printing ${_activePrintFileName ?? ''}...',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.bold,
                                    color: Palette.purpleDark,
                                  ),
                                ),
                              ),
                              Text(
                                '${(_activePrintProgress.clamp(0.0, 1.0) * 100).round()}%',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.bold,
                                  color: Palette.purpleDark,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 7),
                          TweenAnimationBuilder<double>(
                            tween: Tween<double>(
                              end: _activePrintProgress.clamp(0.02, 1.0),
                            ),
                            duration: const Duration(milliseconds: 220),
                            curve: Curves.easeOut,
                            builder: (context, val, _) {
                              return ClipRRect(
                                borderRadius: BorderRadius.circular(4),
                                child: LinearProgressIndicator(
                                  value: val,
                                  minHeight: 6,
                                  backgroundColor:
                                      Palette.purpleDark.withValues(alpha: 0.14),
                                  valueColor:
                                      const AlwaysStoppedAnimation<Color>(
                                    Palette.purpleDark,
                                  ),
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: NeuButton(
                        onPressed: () => _cancelToken?.cancel(),
                        color: Palette.pink,
                        padding: const EdgeInsets.symmetric(
                          vertical: 13,
                          horizontal: 20,
                        ),
                        child: const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.stop_circle_outlined,
                                size: 18, color: Palette.pinkDark),
                            SizedBox(width: 8),
                            Text(
                              'Cancel Printing',
                              style: TextStyle(color: Palette.pinkDark),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ]
                  else if (failedCount > 0 && readyCount > 0)
                    Row(
                      children: [
                        Expanded(
                          child: NeuButton(
                            onPressed: () =>
                                _startPrinting(onlyRetryFailed: true),
                            color: Palette.pink,
                            padding: const EdgeInsets.symmetric(
                              vertical: 15,
                              horizontal: 16,
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(
                                  Icons.refresh,
                                  size: 18,
                                  color: Palette.pinkDark,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  'Retry $failedCount failed',
                                  style: const TextStyle(
                                    color: Palette.pinkDark,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        NeuButton(
                          onPressed: () => _startPrinting(onlyRetryFailed: false),
                          color: Palette.purple,
                          padding: const EdgeInsets.symmetric(
                            vertical: 15,
                            horizontal: 18,
                          ),
                          child: const Text(
                            'Print all',
                            style: TextStyle(color: Palette.purpleDark),
                          ),
                        ),
                      ],
                    )
                  else
                    SizedBox(
                      width: double.infinity,
                      child: NeuButton(
                        onPressed: _queue.isEmpty ? null : _startPrinting,
                        color: Palette.purple,
                        padding: const EdgeInsets.symmetric(
                          vertical: 16,
                          horizontal: 28,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.print, color: Palette.purpleDark),
                            const SizedBox(width: 10),
                            Text(
                              readyCount == _queue.length && _queue.isNotEmpty
                                  ? 'Print ${_queue.length} file${_queue.length == 1 ? '' : 's'} again'
                                  : 'Print ${_queue.length} file${_queue.length == 1 ? '' : 's'}',
                              style: const TextStyle(
                                fontSize: 15.5,
                                color: Palette.purpleDark,
                              ),
                            ),
                          ],
                        ),
                      ),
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

class _AddFileCard extends StatelessWidget {
  final VoidCallback? onTap;
  const _AddFileCard({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Opacity(
        opacity: onTap == null ? 0.5 : 1.0,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
          child: const NeuContainer(
            color: Palette.blue,
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.add_circle_outline,
                    size: 46,
                    color: Palette.blueDark,
                  ),
                  SizedBox(height: 10),
                  Text(
                    'Add another file',
                    style: TextStyle(
                      color: Palette.blueDark,
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                  SizedBox(height: 4),
                  Text(
                    'PDF, Image, SVG, MD, CSV, Text',
                    style: TextStyle(
                      color: Palette.blueDark,
                      fontSize: 11.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
