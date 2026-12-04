import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../services/file_validator_service.dart';
import '../services/printer_settings_service.dart';
import '../services/printer_socket_service.dart';
import '../widgets/neumorphic_ui.dart';
import 'print_queue_screen.dart';
import 'printer_settings_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  PrinterProbeResult? _probe;
  bool _checking = true;
  String _printerName = PrinterSettingsService.defaultName;
  String _printerAddress =
      '${PrinterSettingsService.defaultIp}:${PrinterSettingsService.defaultPort}';
  List<PrintHistoryEntry> _history = [];

  @override
  void initState() {
    super.initState();
    _refreshAll();
  }

  Future<void> _refreshAll() async {
    await Future.wait([
      _checkPrinterStatus(),
      _loadHistory(),
    ]);
  }

  Future<void> _loadHistory() async {
    try {
      final items = await PrinterSettingsService.getHistory();
      if (mounted) setState(() => _history = items);
    } catch (_) {
      // Ignore in test environments without SharedPreferences plugin
    }
  }

  Future<void> _checkPrinterStatus() async {
    if (mounted) setState(() => _checking = true);
    try {
      final addr = await PrinterSettingsService.getPrinterAddress();
      if (mounted) {
        setState(() {
          _printerName = addr.name;
          _printerAddress = '${addr.ip}:${addr.port}';
        });
      }
      final probe = await PrinterSocketService.probePrinter(
        printerIp: addr.ip,
        printerPort: addr.port,
      );
      if (mounted) {
        setState(() {
          _probe = probe;
          _checking = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _checking = false);
      }
    }
  }

  Future<void> _openSettings() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => const PrinterSettingsScreen(),
      ),
    );
    if (changed == true) {
      _checkPrinterStatus();
    }
  }

  Future<void> _openQueue(List<String> filePaths) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PrintQueueScreen(initialFilePaths: filePaths),
      ),
    );
    if (mounted) {
      _refreshAll();
    }
  }

  Future<void> _pickFiles() async {
    final result = await FilePicker.platform.pickFiles(allowMultiple: true);
    if (result == null || !mounted) return;

    final pickedPaths = result.files
        .map((f) => f.path)
        .whereType<String>()
        .toList();
    if (pickedPaths.isEmpty) return;

    final batch = FileValidatorService.validateBatch(pickedPaths);

    if (batch.acceptedPaths.isEmpty) {
      _showRejectionDialog(batch.rejectionMessages);
      return;
    }

    // Open queue with all paths — PrintQueueScreen accepts the valid ones and
    // shows a consolidated summary if any unsupported files were also selected.
    await _openQueue(pickedPaths);
  }

  Future<void> _openQuickNoteSheet() async {
    final titleCtrl = TextEditingController();
    final bodyCtrl = TextEditingController();

    final createdPath = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        final bottomInset = MediaQuery.of(sheetCtx).viewInsets.bottom;
        return Padding(
          padding: EdgeInsets.only(bottom: bottomInset),
          child: Container(
            padding: const EdgeInsets.fromLTRB(22, 14, 22, 24),
            decoration: const BoxDecoration(
              color: kNeuBackground,
              borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.black26,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Quick Note to Print',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: Palette.ink,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Type or paste any text, Wi-Fi password, list, or code snippet.',
                  style: TextStyle(fontSize: 12.5, color: Palette.inkMuted),
                ),
                const SizedBox(height: 14),
                NeuTextField(
                  controller: titleCtrl,
                  hintText: 'Title (optional, e.g. Shopping List)',
                ),
                const SizedBox(height: 12),
                NeuTextField(
                  controller: bodyCtrl,
                  hintText: 'Write or paste your note here...',
                  minLines: 4,
                  maxLines: 8,
                  keyboardType: TextInputType.multiline,
                ),
                const SizedBox(height: 16),
                NeuButton(
                  color: Palette.purple,
                  onPressed: () async {
                    final text = bodyCtrl.text.trim();
                    if (text.isEmpty) return;
                    final rawTitle = titleCtrl.text.trim();
                    final safeName = rawTitle.isEmpty
                        ? 'quick_note_${DateTime.now().millisecondsSinceEpoch}'
                        : rawTitle.replaceAll(RegExp(r'[^a-zA-Z0-9_\- ]'), '_');
                    final dir = await getTemporaryDirectory();
                    final outFile = File('${dir.path}/$safeName.txt');
                    final content =
                        rawTitle.isEmpty ? text : '$rawTitle\n${'=' * rawTitle.length}\n\n$text';
                    await outFile.writeAsString(content);
                    if (sheetCtx.mounted) {
                      Navigator.of(sheetCtx).pop(outFile.path);
                    }
                  },
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.print_outlined, color: Palette.purpleDark),
                      SizedBox(width: 10),
                      Text(
                        'Add to Print Queue',
                        style: TextStyle(color: Palette.purpleDark),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );

    titleCtrl.dispose();
    bodyCtrl.dispose();

    if (createdPath != null && mounted) {
      await _openQueue([createdPath]);
    }
  }

  void _showSupportedFormatsSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: kNeuBackground,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.black26,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Supported Formats',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: Palette.ink,
              ),
            ),
            const SizedBox(height: 14),
            const _FormatRow(
              icon: Icons.picture_as_pdf,
              color: Palette.pinkDark,
              title: 'PDF Documents',
              detail: 'Multi-page PDFs with page range, N-up, and duplex',
            ),
            const _FormatRow(
              icon: Icons.image,
              color: Palette.blueDark,
              title: 'Images & Vectors',
              detail: 'PNG, JPEG, WebP, GIF, BMP, TIFF, SVG (auto-oriented)',
            ),
            const _FormatRow(
              icon: Icons.table_chart,
              color: Palette.greenDark,
              title: 'Tables & Markdown',
              detail: 'CSV spreadsheets (repeated headers), Markdown (.md)',
            ),
            const _FormatRow(
              icon: Icons.code,
              color: Palette.purpleDark,
              title: 'Plain Text & Source Code',
              detail: 'TXT, LOG, JSON, YAML, XML, Dart, Python, JS/TS, Java, C/C++, SQL',
            ),
            const Divider(height: 24),
            const Text(
              'Why not Word, PowerPoint, or Excel?',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 13,
                color: Palette.ink,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Export Office files to PDF first so layout, fonts, and tables print 100% accurately.',
              style: TextStyle(fontSize: 12.5, color: Palette.inkMuted),
            ),
          ],
        ),
      ),
    );
  }

  void _showRejectionDialog(List<String> reasons) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: kNeuBackground,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text(
          "Can't print this file",
          style: TextStyle(fontWeight: FontWeight.bold, color: Palette.ink),
        ),
        content: Text(
          reasons.join('\n\n'),
          style: const TextStyle(color: Palette.ink, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text(
              'OK',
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

  Future<void> _reprintHistoryEntry(PrintHistoryEntry entry) async {
    if (entry.filePath.isEmpty || !File(entry.filePath).existsSync()) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: Palette.pink,
          behavior: SnackBarBehavior.floating,
          content: Text(
            'Original file is no longer at that location on device.',
            style: TextStyle(
              color: Palette.pinkDark,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      );
      return;
    }
    await _openQueue([entry.filePath]);
  }

  String _formatRelativeTime(DateTime time) {
    final diff = DateTime.now().difference(time);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inHours < 1) return '${diff.inMinutes}m ago';
    if (diff.inDays < 1) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    return '${time.month}/${time.day}';
  }

  @override
  Widget build(BuildContext context) {
    final online = _probe?.reachable;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'WiFi Printer',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        backgroundColor: kNeuBackground,
        elevation: 0,
        actions: [
          IconButton(
            tooltip: 'Supported formats',
            icon: const Icon(Icons.info_outline, color: Palette.inkMuted),
            onPressed: _showSupportedFormatsSheet,
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: IconButton(
              tooltip: 'Printer settings',
              icon: const Icon(Icons.settings, color: Palette.purpleDark),
              onPressed: _openSettings,
            ),
          ),
        ],
      ),
      body: RefreshIndicator(
        color: Palette.purpleDark,
        onRefresh: _refreshAll,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 28),
          children: [
            // --- Interactive Printer Status Card ---
            _PrinterStatusCard(
              printerName: _printerName,
              address: _printerAddress,
              checking: _checking,
              online: online,
              latencyMs: _probe?.latencyMs,
              onRefresh: _checkPrinterStatus,
              onConfigure: _openSettings,
            ),

            const SizedBox(height: 36),

            // --- Hero Print Mark ---
            const Center(
              child: NeuContainer(
                height: 112,
                width: 112,
                borderRadius: 56,
                color: Palette.purple,
                child: Center(
                  child: Icon(Icons.print, size: 46, color: Palette.purpleDark),
                ),
              ),
            ),

            const SizedBox(height: 30),

            // --- Primary CTA: Multi-file Picker ---
            NeuButton(
              onPressed: _pickFiles,
              color: Palette.blue,
              padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 24),
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.folder_open, color: Palette.blueDark),
                  SizedBox(width: 12),
                  Text(
                    'Choose files to print',
                    style: TextStyle(
                      fontSize: 15.5,
                      color: Palette.blueDark,
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 14),

            // --- Secondary Quick Actions ---
            Row(
              children: [
                Expanded(
                  child: NeuButton(
                    onPressed: _openQuickNoteSheet,
                    color: kNeuBackground,
                    padding: const EdgeInsets.symmetric(
                      vertical: 13,
                      horizontal: 12,
                    ),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.edit_note,
                          size: 20,
                          color: Palette.purpleDark,
                        ),
                        SizedBox(width: 8),
                        Text(
                          'Quick Note',
                          style: TextStyle(
                            fontSize: 13.5,
                            color: Palette.purpleDark,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: NeuButton(
                    onPressed: _openSettings,
                    color: kNeuBackground,
                    padding: const EdgeInsets.symmetric(
                      vertical: 13,
                      horizontal: 12,
                    ),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.wifi_find,
                          size: 19,
                          color: Palette.greenDark,
                        ),
                        SizedBox(width: 8),
                        Text(
                          'Find Printer',
                          style: TextStyle(
                            fontSize: 13.5,
                            color: Palette.greenDark,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),

            const SizedBox(height: 16),

            const Text(
              'Or share / "Open with" any file directly from another app',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, color: Palette.inkMuted),
            ),

            // --- Recent Prints History ---
            if (_history.isNotEmpty) ...[
              const SizedBox(height: 30),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Recent prints',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                      color: Palette.ink,
                    ),
                  ),
                  TextButton(
                    onPressed: () async {
                      await PrinterSettingsService.clearHistory();
                      if (mounted) setState(() => _history = []);
                    },
                    child: const Text(
                      'Clear',
                      style: TextStyle(fontSize: 12, color: Palette.inkMuted),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              for (final item in _history.take(5))
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: NeuButton(
                    onPressed: () => _reprintHistoryEntry(item),
                    color: kNeuBackground,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    borderRadius: 14,
                    child: Row(
                      children: [
                        Icon(
                          item.success
                              ? Icons.check_circle_outline
                              : Icons.error_outline,
                          size: 19,
                          color: item.success
                              ? Palette.greenDark
                              : Palette.pinkDark,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.fileName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: Palette.ink,
                                ),
                              ),
                              Text(
                                '${item.pageCount}p × ${item.copies}  •  ${_formatRelativeTime(item.timestamp)}',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.normal,
                                  color: Palette.inkMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Icon(
                          Icons.replay,
                          size: 16,
                          color: Palette.purpleDark,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PrinterStatusCard extends StatelessWidget {
  final String printerName;
  final String address;
  final bool checking;
  final bool? online;
  final int? latencyMs;
  final VoidCallback onRefresh;
  final VoidCallback onConfigure;

  const _PrinterStatusCard({
    required this.printerName,
    required this.address,
    required this.checking,
    required this.online,
    required this.latencyMs,
    required this.onRefresh,
    required this.onConfigure,
  });

  @override
  Widget build(BuildContext context) {
    final Color bgColor;
    final Color accent;
    final String statusText;

    if (checking) {
      bgColor = kNeuBackground;
      accent = Palette.inkMuted;
      statusText = 'Checking printer...';
    } else if (online == true) {
      bgColor = Palette.green;
      accent = Palette.greenDark;
      statusText =
          latencyMs != null ? 'Online  •  $latencyMs ms' : 'Printer online';
    } else {
      bgColor = Palette.pink;
      accent = Palette.pinkDark;
      statusText = 'Printer unreachable';
    }

    return NeuContainer(
      color: bgColor,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      borderRadius: 18,
      child: Row(
        children: [
          GestureDetector(
            onTap: onRefresh,
            child: Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.7),
                shape: BoxShape.circle,
              ),
              child: Center(
                child: checking
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: accent,
                        ),
                      )
                    : Icon(
                        online == true
                            ? Icons.wifi_tethering
                            : Icons.wifi_tethering_off,
                        size: 20,
                        color: accent,
                      ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: GestureDetector(
              onTap: onRefresh,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    statusText,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.bold,
                      color: accent,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '$printerName  •  $address',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: accent.withValues(alpha: 0.85),
                    ),
                  ),
                ],
              ),
            ),
          ),
          IconButton(
            tooltip: online == false ? 'Configure printer' : 'Refresh status',
            onPressed: online == false ? onConfigure : onRefresh,
            icon: Icon(
              online == false ? Icons.tune : Icons.refresh,
              size: 20,
              color: accent,
            ),
          ),
        ],
      ),
    );
  }
}

class _FormatRow extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String detail;

  const _FormatRow({
    required this.icon,
    required this.color,
    required this.title,
    required this.detail,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13.5,
                    color: Palette.ink,
                  ),
                ),
                Text(
                  detail,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Palette.inkMuted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
