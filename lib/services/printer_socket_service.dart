import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'printer_settings_service.dart';

/// Cooperative cancellation token passed through the print pipeline & socket
/// transfer so the user can abort an in-progress job cleanly.
class PrintCancellationToken {
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  void cancel() {
    _cancelled = true;
  }
}

/// Every distinct failure mode the UI needs to explain to the user
/// differently.
enum PrintJobFailureReason {
  connectionRefused, // printer/router reachable but port closed
  connectionTimeout, // router/printer unreachable (wrong IP, off, wifi down)
  networkUnreachable, // phone not on the same LAN / no wifi at all
  streamInterrupted, // connection dropped mid-transfer
  cancelled, // user cancelled mid-transfer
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

/// Detailed result from probing the configured printer socket.
class PrinterProbeResult {
  final bool reachable;
  final String ip;
  final int port;
  final int? latencyMs;
  final PrintJobFailureReason? failureReason;
  final String message;

  const PrinterProbeResult({
    required this.reachable,
    required this.ip,
    required this.port,
    this.latencyMs,
    this.failureReason,
    required this.message,
  });
}

class PrinterSocketService {
  static String get defaultPrinterIp => PrinterSettingsService.defaultIp;
  static int get defaultPrinterPort => PrinterSettingsService.defaultPort;

  static const Duration connectTimeout = Duration(seconds: 6);
  static const int _chunkSize = 16384; // 16 KB chunks for smooth live progress
  static const int _chunksPerFlush = 2; // flush every 32 KB for honest pacing

  /// Sends a fully-encoded PCL byte stream to the printer over raw TCP.
  /// Reports smooth progress via [onProgress] and respects [cancellationToken].
  static Future<PrintJobResult> sendPrintJob({
    required Uint8List pclData,
    String? printerIp,
    int? printerPort,
    void Function(int bytesSent, int totalBytes)? onProgress,
    PrintCancellationToken? cancellationToken,
  }) async {
    final addr = await PrinterSettingsService.getPrinterAddress();
    final ip = printerIp ?? addr.ip;
    final port = printerPort ?? addr.port;

    if (cancellationToken?.isCancelled == true) {
      return const PrintJobResult.failure(PrintJobFailureReason.cancelled);
    }

    Socket? socket;
    try {
      socket = await Socket.connect(
        ip,
        port,
        timeout: connectTimeout,
      );
      socket.setOption(SocketOption.tcpNoDelay, true);
    } on SocketException catch (e) {
      return PrintJobResult.failure(_classifySocketException(e), e.toString());
    } on TimeoutException catch (e) {
      return PrintJobResult.failure(
        PrintJobFailureReason.connectionTimeout,
        e.toString(),
      );
    } catch (e) {
      return PrintJobResult.failure(PrintJobFailureReason.unknown, e.toString());
    }

    try {
      var sent = 0;
      var chunksSinceFlush = 0;
      final total = pclData.length;

      while (sent < total) {
        if (cancellationToken?.isCancelled == true) {
          return const PrintJobResult.failure(PrintJobFailureReason.cancelled);
        }

        final end = (sent + _chunkSize > total) ? total : sent + _chunkSize;
        socket.add(Uint8List.sublistView(pclData, sent, end));
        sent = end;
        chunksSinceFlush++;

        if (chunksSinceFlush >= _chunksPerFlush || sent >= total) {
          await socket.flush();
          chunksSinceFlush = 0;
        }
        onProgress?.call(sent, total);
        // Yield briefly to the event loop so Flutter paints live progress bars smoothly.
        await Future<void>.delayed(Duration.zero);
      }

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
        // already closed — safe to ignore
      }
    }
  }

  /// Probes the printer socket and returns latency + exact diagnostic message.
  static Future<PrinterProbeResult> probePrinter({
    String? printerIp,
    int? printerPort,
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final addr = await PrinterSettingsService.getPrinterAddress();
    final ip = printerIp ?? addr.ip;
    final port = printerPort ?? addr.port;

    final sw = Stopwatch()..start();
    try {
      final socket = await Socket.connect(ip, port, timeout: timeout);
      sw.stop();
      socket.destroy();
      return PrinterProbeResult(
        reachable: true,
        ip: ip,
        port: port,
        latencyMs: sw.elapsedMilliseconds,
        message: 'Connected to $ip:$port in ${sw.elapsedMilliseconds} ms.',
      );
    } on SocketException catch (e) {
      sw.stop();
      final reason = _classifySocketException(e);
      return PrinterProbeResult(
        reachable: false,
        ip: ip,
        port: port,
        failureReason: reason,
        message: messageFor(reason, ip: ip, port: port),
      );
    } on TimeoutException {
      sw.stop();
      return PrinterProbeResult(
        reachable: false,
        ip: ip,
        port: port,
        failureReason: PrintJobFailureReason.connectionTimeout,
        message: messageFor(
          PrintJobFailureReason.connectionTimeout,
          ip: ip,
          port: port,
        ),
      );
    } catch (_) {
      sw.stop();
      return PrinterProbeResult(
        reachable: false,
        ip: ip,
        port: port,
        failureReason: PrintJobFailureReason.unknown,
        message: messageFor(PrintJobFailureReason.unknown, ip: ip, port: port),
      );
    }
  }

  /// Quick boolean reachability check (delegates to [probePrinter]).
  static Future<bool> isPrinterReachable({
    String? printerIp,
    int? printerPort,
  }) async {
    final probe = await probePrinter(
      printerIp: printerIp,
      printerPort: printerPort,
    );
    return probe.reachable;
  }

  static PrintJobFailureReason _classifySocketException(SocketException e) {
    final code = e.osError?.errorCode;
    // ECONNREFUSED: 111 (Linux/Android), 10061 (Windows), 61 (macOS/iOS)
    if (code == 111 ||
        code == 10061 ||
        code == 61 ||
        e.message.toLowerCase().contains('refused')) {
      return PrintJobFailureReason.connectionRefused;
    }
    // ETIMEDOUT: 110 (Linux/Android), 10060 (Windows), 60 (macOS/iOS)
    if (code == 110 ||
        code == 10060 ||
        code == 60 ||
        e.message.toLowerCase().contains('timed out')) {
      return PrintJobFailureReason.connectionTimeout;
    }
    return PrintJobFailureReason.networkUnreachable;
  }

  /// Human-readable, actionable failure messages using the actual IP & port.
  static String messageFor(
    PrintJobFailureReason reason, {
    String? ip,
    int? port,
  }) {
    final target = (ip != null && port != null) ? '$ip:$port' : 'the printer';
    final portText = port != null ? 'port $port' : 'port 9100';

    switch (reason) {
      case PrintJobFailureReason.connectionRefused:
        return "Printer at $target refused the connection on $portText. "
            'Make sure the printer is powered on and USB printer sharing is enabled on your router.';
      case PrintJobFailureReason.connectionTimeout:
        return "Timed out connecting to $target. Check that you're on the same Wi-Fi network and the IP address is correct.";
      case PrintJobFailureReason.networkUnreachable:
        return "Can't reach $target. Check your Wi-Fi connection (turn off mobile data/VPN if needed).";
      case PrintJobFailureReason.streamInterrupted:
        return 'Connection dropped while sending data to $target. Check the printer and try again.';
      case PrintJobFailureReason.cancelled:
        return 'Print job was cancelled.';
      case PrintJobFailureReason.unknown:
        return 'Something went wrong communicating with $target. Please try again.';
    }
  }
}
