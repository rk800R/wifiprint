import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../models/print_settings.dart';
import '../models/queued_file.dart';
import '../services/file_validator_service.dart';
import '../services/print_job_orchestrator.dart';
import '../widgets/neumorphic_ui.dart';
import '../widgets/settings_panel.dart';
import '../widgets/queued_file_card.dart';

class PrintQueueScreen extends StatefulWidget {
  final List<String> initialFilePaths;
  const PrintQueueScreen({super.key, required this.initialFilePaths});

  @override
  State<PrintQueueScreen> createState() => _PrintQueueScreenState();
}

class _PrintQueueScreenState extends State<PrintQueueScreen> {
  final List<QueuedFile> _queue = [];
  PrintSettings _settings = PrintSettings();
  final _pageController = PageController(viewportFraction: 0.85);
  bool _isPrinting = false;

  @override
  void initState() {
    super.initState();
    for (final path in widget.initialFilePaths) {
      _tryAddFile(path);
    }
  }

  void _tryAddFile(String path) {
    final validation = FileValidatorService.validate(path);
    switch (validation) {
      case FileValidationAccepted(fileType: final type):
        setState(() {
          _queue.add(QueuedFile(
            id: const Uuid().v4(),
            filePath: path,
            fileName: path.split('/').last,
            fileType: type,
          ));
        });
      case FileValidationRejected(reason: final reason):
        _showRejectionDialog(reason);
    }
  }

  Future<void> _onAddPressed() async {
    final result = await FilePicker.platform.pickFiles(allowMultiple: true);
    if (result == null) return;
    for (final f in result.files) {
      if (f.path != null) _tryAddFile(f.path!);
    }
  }

  void _showRejectionDialog(String reason) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: kNeuBackground,
        title: const Text("Can't add this file"),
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

  void _removeFile(String id) {
    setState(() => _queue.removeWhere((f) => f.id == id));
  }

  Future<void> _startPrinting() async {
    if (_queue.isEmpty) return;
    setState(() => _isPrinting = true);

    await PrintJobOrchestrator.runQueue(
      queue: _queue,
      settings: _settings,
      onUpdate: (update) {
        setState(() {
          update.file.status = switch (update.stage) {
            PrintPipelineStage.rasterizing => QueuedFileStatus.rasterizing,
            PrintPipelineStage.encoding => QueuedFileStatus.encoding,
            PrintPipelineStage.sending => QueuedFileStatus.sending,
            PrintPipelineStage.done => QueuedFileStatus.ready,
            PrintPipelineStage.failed => QueuedFileStatus.failed,
          };
          update.file.errorMessage = update.errorMessage;
        });
      },
    );

    setState(() => _isPrinting = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kNeuBackground,
      appBar: AppBar(
        title: const Text('Print Queue'),
        backgroundColor: kNeuBackground,
        elevation: 0,
        iconTheme: const IconThemeData(color: Colors.black54),
      ),
      body: Column(
        children: [
          Expanded(
            flex: 3,
            child: PageView.builder(
              controller: _pageController,
              itemCount: _queue.length + 1,
              itemBuilder: (context, index) {
                if (index == _queue.length) {
                  return _AddFileCard(onTap: _onAddPressed);
                }
                final file = _queue[index];
                return QueuedFileCard(
                  file: file,
                  onRemove: () => _removeFile(file.id),
                );
              },
            ),
          ),
          Expanded(
            flex: 4,
            child: SettingsPanel(
              settings: _settings,
              onChanged: (updated) => setState(() => _settings = updated),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: NeuButton(
                onPressed: (_queue.isEmpty || _isPrinting) ? null : _startPrinting,
                color: Palette.purple,
                padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 32),
                child: _isPrinting
                    ? const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Palette.purpleDark)),
                          SizedBox(width: 12),
                          Text('Printing...', style: TextStyle(color: Palette.purpleDark)),
                        ],
                      )
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.print, color: Palette.purpleDark),
                          const SizedBox(width: 12),
                          Text('Print ${_queue.length} file${_queue.length == 1 ? '' : 's'}', style: const TextStyle(color: Palette.purpleDark)),
                        ],
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AddFileCard extends StatelessWidget {
  final VoidCallback onTap;
  const _AddFileCard({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 24),
            child: const NeuContainer(
              color: Palette.blue,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.add_circle_outline, size: 48, color: Palette.blueDark),
                    SizedBox(height: 12),
                    Text('Add another file', style: TextStyle(color: Palette.blueDark, fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
            ),
          ),
    );
  }
}