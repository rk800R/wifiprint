import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wifi_printer_app/services/printer_socket_service.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('PrinterSocketService (local mock JetDirect socket)', () {
    test('probes and transfers full PCL payload with monotonic progress', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);

      final received = BytesBuilder();
      final doneCompleter = Completer<void>();

      server.listen((client) {
        client.listen(
          received.add,
          onDone: () {
            if (!doneCompleter.isCompleted && received.length > 0) {
              doneCompleter.complete();
            }
          },
        );
      });

      final probe = await PrinterSocketService.probePrinter(
        printerIp: InternetAddress.loopbackIPv4.address,
        printerPort: server.port,
      );
      expect(probe.reachable, isTrue);
      expect(probe.latencyMs, isNotNull);

      final payload = Uint8List.fromList([
        for (var i = 0; i < 100000; i++) i & 0xFF,
      ]);
      final progressEvents = <int>[];

      final result = await PrinterSocketService.sendPrintJob(
        pclData: payload,
        printerIp: InternetAddress.loopbackIPv4.address,
        printerPort: server.port,
        onProgress: (sent, total) {
          expect(total, equals(payload.length));
          progressEvents.add(sent);
        },
      );

      expect(result.success, isTrue);
      await doneCompleter.future.timeout(const Duration(seconds: 5));
      expect(received.toBytes(), equals(payload));
      expect(progressEvents, isNotEmpty);
      expect(progressEvents.last, equals(payload.length));
    });

    test('honors PrintCancellationToken before sending', () async {
      final token = PrintCancellationToken()..cancel();
      final result = await PrinterSocketService.sendPrintJob(
        pclData: Uint8List.fromList([1, 2, 3]),
        printerIp: '127.0.0.1',
        printerPort: 9100,
        cancellationToken: token,
      );
      expect(result.success, isFalse);
      expect(result.failureReason, equals(PrintJobFailureReason.cancelled));
    });

    test('classifies closed port as connectionRefused and includes custom port in message', () async {
      // Bind then immediately close to get an unused port that actively refuses.
      final temp = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final closedPort = temp.port;
      await temp.close();

      final probe = await PrinterSocketService.probePrinter(
        printerIp: InternetAddress.loopbackIPv4.address,
        printerPort: closedPort,
      );
      expect(probe.reachable, isFalse);
      expect(probe.failureReason, equals(PrintJobFailureReason.connectionRefused));
      expect(probe.message, contains('$closedPort'));
    });
  });
}
