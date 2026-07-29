import 'package:flutter/material.dart';
import '../widgets/neumorphic_ui.dart';
import '../services/printer_settings_service.dart';

class PrinterSettingsScreen extends StatefulWidget {
  const PrinterSettingsScreen({super.key});

  @override
  State<PrinterSettingsScreen> createState() => _PrinterSettingsScreenState();
}

class _PrinterSettingsScreenState extends State<PrinterSettingsScreen> {
  final _formKey = GlobalKey<FormState>();
  late TextEditingController _ipController;
  late TextEditingController _portController;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _ipController = TextEditingController();
    _portController = TextEditingController();
    _loadSaved();
  }

  Future<void> _loadSaved() async {
    final addr = await PrinterSettingsService.getPrinterAddress();
    _ipController.text = addr.ip;
    _portController.text = addr.port.toString();
  }

  @override
  void dispose() {
    _ipController.dispose();
    _portController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);

    await PrinterSettingsService.setPrinterIp(_ipController.text.trim());
    await PrinterSettingsService.setPrinterPort(int.parse(_portController.text.trim()));

    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        backgroundColor: Palette.green,
        content: Text('Printer settings saved', style: TextStyle(color: Palette.greenDark, fontWeight: FontWeight.bold)),
      ),
    );
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kNeuBackground,
      appBar: AppBar(
        title: const Text('Printer Connection'),
        backgroundColor: kNeuBackground,
        elevation: 0,
        iconTheme: const IconThemeData(color: Colors.black54),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            const Text('Printer IP address', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.black54)),
            const SizedBox(height: 8),
            NeuTextField(
              controller: _ipController,
              color: Palette.blue,
              hintText: 'e.g. 192.168.1.1',
              prefixIcon: const Icon(Icons.router, color: Palette.blueDark),
              keyboardType: TextInputType.url,
              autocorrect: false,
              validator: (value) {
                if (value == null || value.trim().isEmpty) return 'Please enter an IP address';
                final parts = value.trim().split('.');
                if (parts.length != 4) return 'Enter a valid IPv4 address';
                for (final p in parts) {
                  final n = int.tryParse(p);
                  if (n == null || n < 0 || n > 255) return 'Enter a valid IPv4 address';
                }
                return null;
              },
            ),
            const SizedBox(height: 24),
            const Text('Port', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.black54)),
            const SizedBox(height: 8),
            NeuTextField(
              controller: _portController,
              color: Palette.yellow,
              hintText: '9100',
              prefixIcon: const Icon(Icons.settings_ethernet, color: Palette.yellowDark),
              keyboardType: TextInputType.number,
              validator: (value) {
                if (value == null || value.trim().isEmpty) return 'Please enter a port number';
                final port = int.tryParse(value.trim());
                if (port == null || port < 1 || port > 65535) return 'Enter a valid port (1–65535)';
                return null;
              },
            ),
            const SizedBox(height: 40),
            Center(
              child: NeuButton(
                onPressed: _saving ? null : _save,
                color: Palette.green,
                padding: const EdgeInsets.symmetric(horizontal: 48, vertical: 16),
                child: _saving
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Palette.greenDark))
                    : const Text('Save Settings', style: TextStyle(color: Palette.greenDark)),
              ),
            ),
            const SizedBox(height: 40),
            Center(
              child: Text(
                'Made by Umair Ali Arif',
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.black54.withValues(alpha: 0.4),
                  letterSpacing: 1.2,
                ),
              ),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }
}