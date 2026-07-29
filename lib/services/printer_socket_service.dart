import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'printer_settings_service.dart';

/// Every distinct failure mode the UI needs to explain to the user
/// differently. Kept as a sealed-ish enum rather than raw exceptions so
/// the print-progress UI can switch on this directly.
enum PrintJobFailureReason {
  connectionRefused,   // printer/router reachable but port 9100 closed
  connectionTimeout,   // router/printer unreachable (wrong IP, off, wifi down)
  networkUnreachable,  // phone not on the same LAN / no wifi at all
  streamInterrupted,   // connection dropped mid-transfer (e.g. printer went to sleep)
  unknown,
}

class PrintJobResult {
  final bool success;
  final PrintJobFailureReason? failureReason;
  final String? debugMessage;

  const PrintJobResult.success()
      : success = true,
        failureReason = null,
        debugMessage = null;

  const PrintJobResult.failure(this.failureReason, [this.debugMessage])
      : success = false;
}

class PrinterSocketService {
  /// Default fallback values — used only when nothing has been saved yet.
  /// Users can override these via [PrinterSettingsScreen].
  static String get defaultPrinterIp => PrinterSettingsService.defaultIp;
  static int get defaultPrinterPort => PrinterSettingsService.defaultPort;

  static const Duration connectTimeout = Duration(seconds: 8);

  /// Sends a fully-encoded PCL byte stream to the printer. If no IP/port
  /// are explicitly passed, reads the saved values from SharedPreferences.
  /// Does NOT retry automatically — retry/backoff decisions belong in the
  /// UI layer so the user sees what's happening (per "fail loud, don't
  /// guess" product principle).
  static Future<PrintJobResult> sendPrintJob({
    required Uint8List pclData,
    String? printerIp,
    int? printerPort,
    void Function(int bytesSent, int totalBytes)? onProgress,
  }) async {
    final addr = await PrinterSettingsService.getPrinterAddress();
    final ip = printerIp ?? addr.ip;
    final port = printerPort ?? addr.port;
    Socket? socket;
    try {
      socket = await Socket.connect(
        ip,
        port,
        timeout: connectTimeout,
      );
    } on SocketException catch (e) {
      // Distinguish "actively refused" (port closed, wrong port) from
      // "nothing there at all" (unreachable host) using the OS error code
      // where available. errno 111 = ECONNREFUSED on Linux/Android.
      if (e.osError?.errorCode == 111) {
        return PrintJobResult.failure(
          PrintJobFailureReason.connectionRefused,
          e.toString(),
        );
      }
      return PrintJobResult.failure(
        PrintJobFailureReason.networkUnreachable,
        e.toString(),
      );
    } on TimeoutException catch (e) {
      return PrintJobResult.failure(
        PrintJobFailureReason.connectionTimeout,
        e.toString(),
      );
    }

    try {
      const chunkSize = 4096;
      var sent = 0;
      while (sent < pclData.length) {
        final end = (sent + chunkSize > pclData.length)
            ? pclData.length
            : sent + chunkSize;
        socket.add(pclData.sublist(sent, end));
        // Flush periodically rather than after every chunk, to avoid
        // hammering the socket with tiny writes on a slow LAN link.
        await socket.flush();
        sent = end;
        onProgress?.call(sent, pclData.length);
      }
      await socket.flush();
      await socket.close();
      return const PrintJobResult.success();
    } on SocketException catch (e) {
      return PrintJobResult.failure(
        PrintJobFailureReason.streamInterrupted,
        e.toString(),
      );
    } catch (e) {
      return PrintJobResult.failure(PrintJobFailureReason.unknown, e.toString());
    } finally {
      try {
        socket.destroy();
      } catch (_) {
        // already closed — fine to ignore
      }
    }
  }

  /// Quick reachability check (no print data sent). Reads saved settings
  /// if no explicit IP/port are provided. Useful for a "Printer: Online /
  /// Offline" status indicator on the home screen, so the user finds out
  /// BEFORE building a whole print queue that the printer is off/unreachable.
  static Future<bool> isPrinterReachable({
    String? printerIp,
    int? printerPort,
  }) async {
    final addr = await PrinterSettingsService.getPrinterAddress();
    final ip = printerIp ?? addr.ip;
    final port = printerPort ?? addr.port;
    try {
      final socket = await Socket.connect(
        ip,
        port,
        timeout: const Duration(seconds: 3),
      );
      socket.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Human-readable messages for each failure reason — used directly by
  /// the print-progress/error UI. Kept centralized so wording stays
  /// consistent across every screen that might surface a print failure.
  static String messageFor(PrintJobFailureReason reason) {
    switch (reason) {
      case PrintJobFailureReason.connectionRefused:
        return "Couldn't reach the printer on port 9100. It might be "
            'turned off, or USB printer sharing may be disabled on the '
            'router.';
      case PrintJobFailureReason.connectionTimeout:
        return "Couldn't connect to the printer in time. Check that "
            "you're on the same WiFi network as the router.";
      case PrintJobFailureReason.networkUnreachable:
        return "Can't reach the router at all. Check your WiFi "
            'connection.';
      case PrintJobFailureReason.streamInterrupted:
        return 'The connection dropped while sending the print job. '
            'Nothing may have printed, or only part of it did — please '
            'check the printer and try again.';
      case PrintJobFailureReason.unknown:
        return 'Something went wrong sending the print job. Please try '
            'again.';
    }
  }
}
