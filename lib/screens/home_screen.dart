import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../widgets/neumorphic_ui.dart';
import '../services/file_validator_service.dart';
import '../services/printer_socket_service.dart';
import 'printer_settings_screen.dart';
import 'print_queue_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool? _printerOnline;

  @override
  void initState() {
    super.initState();
    _checkPrinterStatus();
  }

  Future<void> _checkPrinterStatus() async {
    final reachable = await PrinterSocketService.isPrinterReachable();
    if (mounted) setState(() => _printerOnline = reachable);
  }

  Future<void> _pickFile() async {
    final result = await FilePicker.platform.pickFiles(allowMultiple: false);
    if (result == null || result.files.single.path == null) return;

    final path = result.files.single.path!;
    final validation = FileValidatorService.validate(path);

    if (!mounted) return;

    switch (validation) {
      case FileValidationAccepted():
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => PrintQueueScreen(initialFilePaths: [path]),
          ),
        );
      case FileValidationRejected(reason: final reason):
        _showRejectionDialog(reason);
    }
  }

  void _showRejectionDialog(String reason) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: kNeuBackground,
        title: const Text("Can't print this file"),
        content: Text(reason),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('WiFi Printer', style: TextStyle(fontWeight: FontWeight.bold)),
        backgroundColor: kNeuBackground,
        elevation: 0,
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16.0),
            child: IconButton(
              icon: const Icon(Icons.settings, color: Palette.purpleDark),
              onPressed: () async {
                final changed = await Navigator.of(context).push<bool>(
                  MaterialPageRoute(
                    builder: (_) => const PrinterSettingsScreen(),
                  ),
                );
                if (changed == true) _checkPrinterStatus();
              },
            ),
          ),
        ],
      ),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _PrinterStatusChip(
              online: _printerOnline,
              onRefresh: _checkPrinterStatus,
            ),
            const SizedBox(height: 40),
            const NeuContainer(
              height: 120,
              width: 120,
              borderRadius: 60,
              color: Palette.purple,
              child: Center(
                child: Icon(Icons.print, size: 48, color: Palette.purpleDark),
              ),
            ),
            const SizedBox(height: 40),
            NeuButton(
              onPressed: _pickFile,
              color: Palette.blue,
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.folder_open, color: Palette.blueDark),
                  SizedBox(width: 12),
                  Text('Choose a file to print', style: TextStyle(color: Palette.blueDark)),
                ],
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Or share a file into this app\nfrom any other app',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey),
            ),
          ],
        ),
      ),
    );
  }
}

class _PrinterStatusChip extends StatelessWidget {
  final bool? online;
  final VoidCallback onRefresh;

  const _PrinterStatusChip({required this.online, required this.onRefresh});

  @override
  Widget build(BuildContext context) {
    final Color color = online == true ? Palette.green : (online == false ? Palette.pink : kNeuBackground);
    final Color darkColor = online == true ? Palette.greenDark : (online == false ? Palette.pinkDark : Colors.grey);
    final String label = online == null ? 'Checking...' : (online == true ? 'Printer online' : 'Printer unreachable');

    return NeuButton(
      onPressed: onRefresh,
      color: color,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      borderRadius: 24,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.circle, color: darkColor, size: 10),
          const SizedBox(width: 8),
          Text(label, style: TextStyle(fontSize: 14, color: darkColor, fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }
}