import 'dart:async';
import 'dart:io';

import 'printer_socket_service.dart';

class DiscoveredPrinter {
  final String ip;
  final int port;
  final int latencyMs;
  final bool isLikelyGateway;

  const DiscoveredPrinter({
    required this.ip,
    required this.port,
    required this.latencyMs,
    this.isLikelyGateway = false,
  });

  String get suggestedName =>
      isLikelyGateway ? 'Router USB Printer ($ip)' : 'Network Printer ($ip)';
}

/// Scans the phone's active Wi-Fi LAN `/24` subnet for open JetDirect raw TCP
/// printer ports (default 9100) so users never have to hunt for IP addresses.
class PrinterDiscoveryService {
  static const int _batchConcurrency = 48;
  static const Duration _probeTimeout = Duration(milliseconds: 450);

  /// Discovers local IPv4 subnets from active network interfaces and probes
  /// every host on [port] in fast parallel batches.
  ///
  /// Calls [onFound] immediately as each printer responds and [onProgress]
  /// with `(scanned, total)` for smooth UI feedback.
  static Future<List<DiscoveredPrinter>> scanLocalNetwork({
    int port = 9100,
    void Function(DiscoveredPrinter printer)? onFound,
    void Function(int scanned, int total)? onProgress,
    PrintCancellationToken? cancellationToken,
  }) async {
    final prefixes = await _detectLocalPrefixes();
    final selfIps = await _detectSelfIps();

    // Build ordered candidate IP list: prioritize `.1` gateways first!
    final candidates = <String>[];
    final seen = <String>{};

    void addCandidate(String ip) {
      if (selfIps.contains(ip)) return;
      if (seen.add(ip)) candidates.add(ip);
    }

    // 1. Always probe `.1` gateways first (router USB printers like ZTE F670L!)
    for (final prefix in prefixes) {
      addCandidate('$prefix.1');
    }
    for (final common in const [
      '192.168.1.1',
      '192.168.0.1',
      '192.168.10.1',
      '192.168.100.1',
      '10.0.0.1',
    ]) {
      addCandidate(common);
    }

    // 2. Then probe the rest of the phone's local `/24` subnet(s)
    for (final prefix in prefixes) {
      for (var host = 2; host <= 254; host++) {
        addCandidate('$prefix.$host');
      }
    }

    final found = <DiscoveredPrinter>[];
    final total = candidates.length;
    var scanned = 0;

    for (var start = 0; start < total; start += _batchConcurrency) {
      if (cancellationToken?.isCancelled == true) break;

      final end =
          (start + _batchConcurrency > total) ? total : start + _batchConcurrency;
      final batch = candidates.sublist(start, end);

      final results = await Future.wait(
        batch.map((ip) => _probeHost(ip, port)),
      );

      for (final hit in results) {
        if (hit != null) {
          found.add(hit);
          onFound?.call(hit);
        }
      }

      scanned = end;
      onProgress?.call(scanned, total);
    }

    // Sort gateways first, then lowest latency.
    found.sort((a, b) {
      if (a.isLikelyGateway != b.isLikelyGateway) {
        return a.isLikelyGateway ? -1 : 1;
      }
      return a.latencyMs.compareTo(b.latencyMs);
    });

    return found;
  }

  static Future<DiscoveredPrinter?> _probeHost(String ip, int port) async {
    final sw = Stopwatch()..start();
    try {
      final socket = await Socket.connect(ip, port, timeout: _probeTimeout);
      sw.stop();
      socket.destroy();
      return DiscoveredPrinter(
        ip: ip,
        port: port,
        latencyMs: sw.elapsedMilliseconds,
        isLikelyGateway: ip.endsWith('.1'),
      );
    } catch (_) {
      return null;
    }
  }

  static Future<List<String>> _detectLocalPrefixes() async {
    final prefixes = <String>{};
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (_isPrivateLanIp(ip)) {
            final parts = ip.split('.');
            if (parts.length == 4) {
              prefixes.add('${parts[0]}.${parts[1]}.${parts[2]}');
            }
          }
        }
      }
    } catch (_) {
      // Fallback to default prefixes below.
    }
    if (prefixes.isEmpty) {
      prefixes.add('192.168.1');
    }
    return prefixes.toList();
  }

  static Future<Set<String>> _detectSelfIps() async {
    final ips = <String>{};
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          ips.add(addr.address);
        }
      }
    } catch (_) {
      // Ignore
    }
    return ips;
  }

  static bool _isPrivateLanIp(String ip) {
    return ip.startsWith('192.168.') ||
        ip.startsWith('10.') ||
        RegExp(r'^172\.(1[6-9]|2[0-9]|3[0-1])\.').hasMatch(ip);
  }
}
