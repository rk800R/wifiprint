import 'package:shared_preferences/shared_preferences.dart';

/// Persists printer connection settings (IP & port) to SharedPreferences
/// so the user only has to configure them once.
class PrinterSettingsService {
  static const String _ipKey = 'printer_ip';
  static const String _portKey = 'printer_port';

  /// Default fallback values — matched to the original hardcoded defaults
  /// in [PrinterSocketService].
  static const String defaultIp = '192.168.1.1';
  static const int defaultPort = 9100;

  // ---------------------------------------------------------------------------
  // Read
  // ---------------------------------------------------------------------------

  static Future<String> getPrinterIp() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_ipKey) ?? defaultIp;
  }

  static Future<int> getPrinterPort() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_portKey) ?? defaultPort;
  }

  /// Convenience: returns both at once to avoid two async calls.
  static Future<({String ip, int port})> getPrinterAddress() async {
    final prefs = await SharedPreferences.getInstance();
    return (
      ip: prefs.getString(_ipKey) ?? defaultIp,
      port: prefs.getInt(_portKey) ?? defaultPort,
    );
  }

  // ---------------------------------------------------------------------------
  // Write
  // ---------------------------------------------------------------------------

  static Future<void> setPrinterIp(String ip) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_ipKey, ip);
  }

  static Future<void> setPrinterPort(int port) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_portKey, port);
  }
}