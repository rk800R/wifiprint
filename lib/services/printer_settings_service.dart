import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/print_settings.dart';

class SavedPrinter {
  final String id;
  final String name;
  final String ip;
  final int port;

  const SavedPrinter({
    required this.id,
    required this.name,
    required this.ip,
    required this.port,
  });

  String get addressLabel => '$ip:$port';

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'ip': ip,
        'port': port,
      };

  factory SavedPrinter.fromJson(Map<String, dynamic> json) => SavedPrinter(
        id: json['id'] as String? ?? '${json['ip']}:${json['port']}',
        name: json['name'] as String? ?? 'WiFi Printer',
        ip: json['ip'] as String? ?? PrinterSettingsService.defaultIp,
        port: (json['port'] as num?)?.toInt() ?? PrinterSettingsService.defaultPort,
      );
}

class PrintHistoryEntry {
  final String id;
  final String fileName;
  final String filePath;
  final DateTime timestamp;
  final int pageCount;
  final int copies;
  final String printerAddress;
  final bool success;
  final String? errorMessage;

  const PrintHistoryEntry({
    required this.id,
    required this.fileName,
    required this.filePath,
    required this.timestamp,
    required this.pageCount,
    required this.copies,
    required this.printerAddress,
    required this.success,
    this.errorMessage,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'fileName': fileName,
        'filePath': filePath,
        'timestamp': timestamp.toIso8601String(),
        'pageCount': pageCount,
        'copies': copies,
        'printerAddress': printerAddress,
        'success': success,
        'errorMessage': errorMessage,
      };

  factory PrintHistoryEntry.fromJson(Map<String, dynamic> json) =>
      PrintHistoryEntry(
        id: json['id'] as String? ?? '',
        fileName: json['fileName'] as String? ?? 'Document',
        filePath: json['filePath'] as String? ?? '',
        timestamp: DateTime.tryParse(json['timestamp'] as String? ?? '') ??
            DateTime.now(),
        pageCount: (json['pageCount'] as num?)?.toInt() ?? 1,
        copies: (json['copies'] as num?)?.toInt() ?? 1,
        printerAddress: json['printerAddress'] as String? ??
            '${PrinterSettingsService.defaultIp}:${PrinterSettingsService.defaultPort}',
        success: json['success'] as bool? ?? true,
        errorMessage: json['errorMessage'] as String?,
      );
}

/// Persists active printer address, saved printer profiles, default print
/// preferences, and recent print history in [SharedPreferences].
class PrinterSettingsService {
  static const String _ipKey = 'printer_ip';
  static const String _portKey = 'printer_port';
  static const String _nameKey = 'printer_name';
  static const String _printersKey = 'saved_printers_v1';
  static const String _historyKey = 'print_history_v1';
  static const String _paperSizeKey = 'pref_paper_size';
  static const String _marginsKey = 'pref_margins';
  static const String _dpiKey = 'pref_dpi';
  static const String _halftoneKey = 'pref_halftone';

  static const String defaultIp = '192.168.1.1';
  static const int defaultPort = 9100;
  static const String defaultName = 'HP LaserJet 1320 (Router USB)';

  static const int _maxHistoryEntries = 15;

  // ---------------------------------------------------------------------------
  // Active Printer Address (backwards-compatible)
  // ---------------------------------------------------------------------------
  static Future<String> getPrinterIp() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_ipKey) ?? defaultIp;
  }

  static Future<int> getPrinterPort() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_portKey) ?? defaultPort;
  }

  static Future<String> getPrinterName() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_nameKey) ?? defaultName;
  }

  static Future<({String ip, int port, String name})> getPrinterAddress() async {
    final prefs = await SharedPreferences.getInstance();
    return (
      ip: prefs.getString(_ipKey) ?? defaultIp,
      port: prefs.getInt(_portKey) ?? defaultPort,
      name: prefs.getString(_nameKey) ?? defaultName,
    );
  }

  static Future<void> setPrinterIp(String ip) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_ipKey, ip);
  }

  static Future<void> setPrinterPort(int port) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_portKey, port);
  }

  static Future<void> setActivePrinter({
    required String ip,
    required int port,
    String? name,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_ipKey, ip);
    await prefs.setInt(_portKey, port);
    if (name != null && name.trim().isNotEmpty) {
      await prefs.setString(_nameKey, name.trim());
    }
  }

  // ---------------------------------------------------------------------------
  // Saved Printer Profiles
  // ---------------------------------------------------------------------------
  static Future<List<SavedPrinter>> getSavedPrinters() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_printersKey);
    if (raw == null || raw.isEmpty) {
      final active = await getPrinterAddress();
      return [
        SavedPrinter(
          id: 'default',
          name: active.name,
          ip: active.ip,
          port: active.port,
        ),
      ];
    }
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      final list = decoded
          .whereType<Map<String, dynamic>>()
          .map(SavedPrinter.fromJson)
          .toList();
      if (list.isEmpty) {
        final active = await getPrinterAddress();
        return [
          SavedPrinter(
            id: 'default',
            name: active.name,
            ip: active.ip,
            port: active.port,
          ),
        ];
      }
      return list;
    } catch (_) {
      return [
        const SavedPrinter(
          id: 'default',
          name: defaultName,
          ip: defaultIp,
          port: defaultPort,
        ),
      ];
    }
  }

  static Future<void> upsertSavedPrinter(SavedPrinter printer) async {
    final printers = await getSavedPrinters();
    final idx = printers.indexWhere(
      (p) => p.id == printer.id || (p.ip == printer.ip && p.port == printer.port),
    );
    if (idx >= 0) {
      printers[idx] = printer;
    } else {
      printers.add(printer);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _printersKey,
      jsonEncode(printers.map((p) => p.toJson()).toList()),
    );
  }

  static Future<void> removeSavedPrinter(String id) async {
    final printers = await getSavedPrinters();
    printers.removeWhere((p) => p.id == id);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _printersKey,
      jsonEncode(printers.map((p) => p.toJson()).toList()),
    );
  }

  // ---------------------------------------------------------------------------
  // Preferred Print Defaults (respecting locked product decisions:
  // duplex always starts OFF, quality defaults to 600 DPI)
  // ---------------------------------------------------------------------------
  static Future<PrintSettings> loadDefaultPrintSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final paperIndex = prefs.getInt(_paperSizeKey);
    final paperSize = (paperIndex != null &&
            paperIndex >= 0 &&
            paperIndex < PaperSize.values.length)
        ? PaperSize.values[paperIndex]
        : PaperSize.a4;

    final margins = prefs.getString(_marginsKey) ?? 'default';
    final dpi = prefs.getInt(_dpiKey) ?? 600;
    final halftoneIndex = prefs.getInt(_halftoneKey);
    final halftoneMode = (halftoneIndex != null &&
            halftoneIndex >= 0 &&
            halftoneIndex < HalftoneMode.values.length)
        ? HalftoneMode.values[halftoneIndex]
        : HalftoneMode.dithered;

    return PrintSettings(
      paperSize: paperSize,
      margins: margins,
      dpi: (dpi == 300 || dpi == 600) ? dpi : 600,
      halftoneMode: halftoneMode,
      duplex: false, // Locked product decision: always starts single-sided
    );
  }

  static Future<void> saveDefaultPrintSettings(PrintSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_paperSizeKey, settings.paperSize.index);
    await prefs.setString(_marginsKey, settings.margins);
    await prefs.setInt(_dpiKey, settings.dpi);
    await prefs.setInt(_halftoneKey, settings.halftoneMode.index);
  }

  // ---------------------------------------------------------------------------
  // Recent Print History
  // ---------------------------------------------------------------------------
  static Future<List<PrintHistoryEntry>> getHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_historyKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(PrintHistoryEntry.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<void> recordHistory(PrintHistoryEntry entry) async {
    final existing = List<PrintHistoryEntry>.from(await getHistory());
    existing.insert(0, entry);
    if (existing.length > _maxHistoryEntries) {
      existing.removeRange(_maxHistoryEntries, existing.length);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _historyKey,
      jsonEncode(existing.map((e) => e.toJson()).toList()),
    );
  }

  static Future<void> clearHistory() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_historyKey);
  }
}
