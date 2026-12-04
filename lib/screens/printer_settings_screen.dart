import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../services/print_job_orchestrator.dart';
import '../services/printer_discovery_service.dart';
import '../services/printer_settings_service.dart';
import '../services/printer_socket_service.dart';
import '../widgets/neumorphic_ui.dart';

class PrinterSettingsScreen extends StatefulWidget {
  const PrinterSettingsScreen({super.key});

  @override
  State<PrinterSettingsScreen> createState() => _PrinterSettingsScreenState();
}

class _PrinterSettingsScreenState extends State<PrinterSettingsScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _ipController;
  late final TextEditingController _portController;

  bool _saving = false;
  bool _testing = false;
  bool _printingTest = false;
  bool _scanning = false;
  double _scanProgress = 0.0;
  PrintCancellationToken? _scanCancelToken;

  PrinterProbeResult? _probeResult;
  List<SavedPrinter> _savedPrinters = [];
  List<DiscoveredPrinter> _discoveredPrinters = [];
  bool _settingsChanged = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController();
    _ipController = TextEditingController();
    _portController = TextEditingController();
    _loadSaved();
  }

  Future<void> _loadSaved() async {
    final addr = await PrinterSettingsService.getPrinterAddress();
    final saved = await PrinterSettingsService.getSavedPrinters();
    if (!mounted) return;
    setState(() {
      _nameController.text = addr.name;
      _ipController.text = addr.ip;
      _portController.text = addr.port.toString();
      _savedPrinters = saved;
    });
  }

  @override
  void dispose() {
    _scanCancelToken?.cancel();
    _nameController.dispose();
    _ipController.dispose();
    _portController.dispose();
    super.dispose();
  }

  String? _validateIp(String? value) {
    if (value == null || value.trim().isEmpty) {
      return 'Please enter an IP address';
    }
    final parts = value.trim().split('.');
    if (parts.length != 4) return 'Enter a valid IPv4 address';
    for (final p in parts) {
      final n = int.tryParse(p);
      if (n == null || n < 0 || n > 255) return 'Enter a valid IPv4 address';
    }
    return null;
  }

  String? _validatePort(String? value) {
    if (value == null || value.trim().isEmpty) {
      return 'Please enter a port number';
    }
    final port = int.tryParse(value.trim());
    if (port == null || port < 1 || port > 65535) {
      return 'Enter a valid port (1–65535)';
    }
    return null;
  }

  Future<void> _testConnection() async {
    if (!_formKey.currentState!.validate()) return;
    final ip = _ipController.text.trim();
    final port = int.parse(_portController.text.trim());

    setState(() {
      _testing = true;
      _probeResult = null;
    });

    final result = await PrinterSocketService.probePrinter(
      printerIp: ip,
      printerPort: port,
    );

    if (!mounted) return;
    setState(() {
      _testing = false;
      _probeResult = result;
    });
  }

  Future<void> _scanNetwork() async {
    if (_scanning) {
      _scanCancelToken?.cancel();
      return;
    }

    final port = int.tryParse(_portController.text.trim()) ??
        PrinterSettingsService.defaultPort;
    final token = PrintCancellationToken();

    setState(() {
      _scanning = true;
      _scanProgress = 0.0;
      _discoveredPrinters = [];
      _scanCancelToken = token;
    });

    final results = await PrinterDiscoveryService.scanLocalNetwork(
      port: port,
      cancellationToken: token,
      onFound: (hit) {
        if (!mounted) return;
        setState(() {
          if (!_discoveredPrinters.any((d) => d.ip == hit.ip)) {
            _discoveredPrinters = [..._discoveredPrinters, hit];
          }
        });
      },
      onProgress: (scanned, total) {
        if (!mounted) return;
        setState(() {
          _scanProgress = total > 0 ? scanned / total : 1.0;
        });
      },
    );

    if (!mounted) return;
    setState(() {
      _scanning = false;
      _scanCancelToken = null;
      _discoveredPrinters = results;
    });

    if (results.isEmpty && !token.isCancelled) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Palette.yellow,
          behavior: SnackBarBehavior.floating,
          content: Text(
            'No printers found on port $port. Make sure Wi-Fi is on and printer sharing is enabled.',
            style: const TextStyle(
              color: Palette.yellowDark,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      );
    }
  }

  Future<void> _printTestPage() async {
    if (!_formKey.currentState!.validate()) return;
    final ip = _ipController.text.trim();
    final port = int.parse(_portController.text.trim());

    setState(() => _printingTest = true);
    final result = await PrintJobOrchestrator.sendTestPage(
      ip: ip,
      port: port,
    );
    if (!mounted) return;
    setState(() => _printingTest = false);

    if (result.success) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: Palette.green,
          behavior: SnackBarBehavior.floating,
          content: Text(
            'Test page sent! Check your printer.',
            style: TextStyle(
              color: Palette.greenDark,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      );
    } else {
      final msg = PrinterSocketService.messageFor(
        result.failureReason ?? PrintJobFailureReason.unknown,
        ip: ip,
        port: port,
      );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Palette.pink,
          behavior: SnackBarBehavior.floating,
          content: Text(
            msg,
            style: const TextStyle(
              color: Palette.pinkDark,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      );
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);

    final ip = _ipController.text.trim();
    final port = int.parse(_portController.text.trim());
    final name = _nameController.text.trim().isEmpty
        ? 'WiFi Printer ($ip)'
        : _nameController.text.trim();

    await PrinterSettingsService.setActivePrinter(
      ip: ip,
      port: port,
      name: name,
    );
    await PrinterSettingsService.upsertSavedPrinter(
      SavedPrinter(
        id: const Uuid().v4(),
        name: name,
        ip: ip,
        port: port,
      ),
    );

    if (!mounted) return;
    setState(() {
      _saving = false;
      _settingsChanged = true;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        backgroundColor: Palette.green,
        behavior: SnackBarBehavior.floating,
        content: Text(
          'Printer settings saved',
          style: TextStyle(
            color: Palette.greenDark,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
    Navigator.of(context).pop(true);
  }

  void _applyDiscovered(DiscoveredPrinter p) {
    setState(() {
      _ipController.text = p.ip;
      _portController.text = p.port.toString();
      if (_nameController.text.trim().isEmpty ||
          _nameController.text == PrinterSettingsService.defaultName) {
        _nameController.text = p.suggestedName;
      }
      _probeResult = PrinterProbeResult(
        reachable: true,
        ip: p.ip,
        port: p.port,
        latencyMs: p.latencyMs,
        message: 'Connected to ${p.ip}:${p.port} in ${p.latencyMs} ms.',
      );
    });
  }

  Future<void> _selectSavedPrinter(SavedPrinter p) async {
    setState(() {
      _nameController.text = p.name;
      _ipController.text = p.ip;
      _portController.text = p.port.toString();
      _probeResult = null;
    });
    await PrinterSettingsService.setActivePrinter(
      ip: p.ip,
      port: p.port,
      name: p.name,
    );
    _settingsChanged = true;
    await _testConnection();
  }

  Future<void> _deleteSavedPrinter(SavedPrinter p) async {
    await PrinterSettingsService.removeSavedPrinter(p.id);
    final updated = await PrinterSettingsService.getSavedPrinters();
    if (!mounted) return;
    setState(() => _savedPrinters = updated);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          Navigator.of(context).pop(_settingsChanged);
        }
      },
      child: Scaffold(
        backgroundColor: kNeuBackground,
        appBar: AppBar(
          title: const Text(
            'Printer Connection',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          backgroundColor: kNeuBackground,
          elevation: 0,
        ),
        body: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(22, 12, 22, 24),
            children: [
              // --- Auto-Find Printer on Wi-Fi ---
              NeuButton(
                onPressed: _scanNetwork,
                color: _scanning ? Palette.yellow : Palette.purple,
                padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 20),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (_scanning)
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: Palette.yellowDark,
                        ),
                      )
                    else
                      const Icon(Icons.wifi_find, color: Palette.purpleDark),
                    const SizedBox(width: 10),
                    Text(
                      _scanning
                          ? 'Scanning Wi-Fi... ${(_scanProgress * 100).round()}% (Tap to stop)'
                          : 'Auto-Find Printer on Wi-Fi',
                      style: TextStyle(
                        color: _scanning
                            ? Palette.yellowDark
                            : Palette.purpleDark,
                      ),
                    ),
                  ],
                ),
              ),

              if (_scanning) ...[
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: _scanProgress > 0 ? _scanProgress : null,
                    minHeight: 5,
                    backgroundColor: Colors.black12,
                    valueColor:
                        const AlwaysStoppedAnimation<Color>(Palette.purpleDark),
                  ),
                ),
              ],

              if (_discoveredPrinters.isNotEmpty) ...[
                const SizedBox(height: 14),
                const Text(
                  'Found on Wi-Fi (tap to select)',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.bold,
                    color: Palette.inkMuted,
                  ),
                ),
                const SizedBox(height: 8),
                for (final p in _discoveredPrinters)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: NeuButton(
                      onPressed: () => _applyDiscovered(p),
                      color: Palette.green,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.print_outlined,
                            color: Palette.greenDark,
                            size: 20,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  p.suggestedName,
                                  style: const TextStyle(
                                    color: Palette.greenDark,
                                    fontSize: 13.5,
                                  ),
                                ),
                                Text(
                                  '${p.ip}:${p.port}  •  ${p.latencyMs} ms',
                                  style: TextStyle(
                                    color:
                                        Palette.greenDark.withValues(alpha: 0.8),
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.normal,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Icon(
                            Icons.arrow_forward_ios,
                            size: 14,
                            color: Palette.greenDark,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],

              // --- Saved Printers Switcher ---
              if (_savedPrinters.length > 1) ...[
                const SizedBox(height: 16),
                const Text(
                  'Saved printers',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Palette.inkMuted,
                    fontSize: 12.5,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final p in _savedPrinters)
                      GestureDetector(
                        onTap: () => _selectSavedPrinter(p),
                        child: NeuContainer(
                          pressed: _ipController.text.trim() == p.ip &&
                              _portController.text.trim() == p.port.toString(),
                          color: _ipController.text.trim() == p.ip &&
                                  _portController.text.trim() ==
                                      p.port.toString()
                              ? Palette.blue
                              : kNeuBackground,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          borderRadius: 20,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '${p.name} (${p.ip})',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: Palette.ink,
                                ),
                              ),
                              if (_savedPrinters.length > 1) ...[
                                const SizedBox(width: 6),
                                GestureDetector(
                                  onTap: () => _deleteSavedPrinter(p),
                                  child: const Icon(
                                    Icons.close,
                                    size: 14,
                                    color: Palette.inkMuted,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ],

              const SizedBox(height: 22),

              // --- Form Fields ---
              const Text(
                'Printer label',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Palette.ink,
                ),
              ),
              const SizedBox(height: 8),
              NeuTextField(
                controller: _nameController,
                hintText: 'e.g. HP LaserJet 1320',
                prefixIcon:
                    const Icon(Icons.label_outline, color: Palette.purpleDark),
              ),
              const SizedBox(height: 18),

              const Text(
                'Printer IP address',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Palette.ink,
                ),
              ),
              const SizedBox(height: 8),
              NeuTextField(
                controller: _ipController,
                color: Palette.blue,
                hintText: 'e.g. 192.168.1.1',
                prefixIcon: const Icon(Icons.router, color: Palette.blueDark),
                keyboardType: TextInputType.url,
                autocorrect: false,
                validator: _validateIp,
              ),
              const SizedBox(height: 18),

              const Text(
                'Port (JetDirect raw TCP)',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Palette.ink,
                ),
              ),
              const SizedBox(height: 8),
              NeuTextField(
                controller: _portController,
                color: Palette.yellow,
                hintText: '9100',
                prefixIcon: const Icon(
                  Icons.settings_ethernet,
                  color: Palette.yellowDark,
                ),
                keyboardType: TextInputType.number,
                validator: _validatePort,
              ),

              // --- Live Probe Diagnosis Banner ---
              if (_probeResult != null) ...[
                const SizedBox(height: 16),
                NeuContainer(
                  color: _probeResult!.reachable ? Palette.green : Palette.pink,
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      Icon(
                        _probeResult!.reachable
                            ? Icons.check_circle
                            : Icons.error_outline,
                        color: _probeResult!.reachable
                            ? Palette.greenDark
                            : Palette.pinkDark,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          _probeResult!.message,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: _probeResult!.reachable
                                ? Palette.greenDark
                                : Palette.pinkDark,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              const SizedBox(height: 24),

              // --- Test & Save Row ---
              Row(
                children: [
                  Expanded(
                    child: NeuButton(
                      onPressed: _testing ? null : _testConnection,
                      color: kNeuBackground,
                      padding: const EdgeInsets.symmetric(vertical: 15),
                      child: Center(
                        child: _testing
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Palette.blueDark,
                                ),
                              )
                            : const Text(
                                'Test Connection',
                                style: TextStyle(color: Palette.blueDark),
                              ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: NeuButton(
                      onPressed: _saving ? null : _save,
                      color: Palette.green,
                      padding: const EdgeInsets.symmetric(vertical: 15),
                      child: Center(
                        child: _saving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Palette.greenDark,
                                ),
                              )
                            : const Text(
                                'Save Settings',
                                style: TextStyle(color: Palette.greenDark),
                              ),
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 14),

              // --- Print Test Page ---
              NeuButton(
                onPressed: _printingTest ? null : _printTestPage,
                color: kNeuBackground,
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (_printingTest)
                      const SizedBox(
                        width: 17,
                        height: 17,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Palette.purpleDark,
                        ),
                      )
                    else
                      const Icon(
                        Icons.fact_check_outlined,
                        size: 19,
                        color: Palette.purpleDark,
                      ),
                    const SizedBox(width: 10),
                    Text(
                      _printingTest ? 'Sending test page...' : 'Print Test Page',
                      style: const TextStyle(color: Palette.purpleDark),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 36),
              Center(
                child: Text(
                  'Made by Umair Ali Arif',
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.black54.withValues(alpha: 0.45),
                    letterSpacing: 1.2,
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
  }
}
