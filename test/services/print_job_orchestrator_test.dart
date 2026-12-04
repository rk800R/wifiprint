import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wifi_printer_app/models/file_type.dart';
import 'package:wifi_printer_app/models/print_settings.dart';
import 'package:wifi_printer_app/models/queued_file.dart';
import 'package:wifi_printer_app/services/print_job_orchestrator.dart';
import 'package:wifi_printer_app/services/printer_settings_service.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('wifiprint_orch_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('runs full pipeline end-to-end and continues batch after one bad file', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);

    final receivedJobs = <Uint8List>[];
    final jobReceived = Completer<void>();

    server.listen((client) {
      final builder = BytesBuilder();
      client.listen(
        builder.add,
        onDone: () {
          if (builder.length > 0) {
            receivedJobs.add(builder.toBytes());
            if (!jobReceived.isCompleted) jobReceived.complete();
          }
        },
      );
    });

    await PrinterSettingsService.setActivePrinter(
      ip: InternetAddress.loopbackIPv4.address,
      port: server.port,
      name: 'Mock JetDirect',
    );

    // Create 1 valid PNG and 1 missing/broken PNG
    final goodPng = File('${tempDir.path}/good.png');
    final sample = img.Image(width: 64, height: 64, numChannels: 3);
    img.fill(sample, color: img.ColorRgb8(255, 255, 255));
    img.fillRect(sample, x1: 10, y1: 10, x2: 50, y2: 50, color: img.ColorRgb8(0, 0, 0));
    await goodPng.writeAsBytes(img.encodePng(sample));

    final badFile = QueuedFile(
      id: 'bad-1',
      filePath: '${tempDir.path}/does_not_exist.png',
      fileName: 'does_not_exist.png',
      fileType: kSupportedFileTypes['png']!,
    );
    final goodFile = QueuedFile(
      id: 'good-1',
      filePath: goodPng.path,
      fileName: 'good.png',
      fileType: kSupportedFileTypes['png']!,
    );

    final stagesByFile = <String, List<PrintPipelineStage>>{};
    final goodProgressTicks = <double>[];
    final summary = await PrintJobOrchestrator.runQueue(
      queue: [badFile, goodFile],
      settings: PrintSettings(dpi: 150),
      onUpdate: (u) {
        stagesByFile.putIfAbsent(u.file.id, () => []).add(u.stage);
        if (u.file.id == 'good-1') {
          goodProgressTicks.add(u.progress);
        }
        u.file.status = switch (u.stage) {
          PrintPipelineStage.rasterizing => QueuedFileStatus.rasterizing,
          PrintPipelineStage.encoding => QueuedFileStatus.encoding,
          PrintPipelineStage.sending => QueuedFileStatus.sending,
          PrintPipelineStage.done => QueuedFileStatus.ready,
          PrintPipelineStage.failed => QueuedFileStatus.failed,
        };
      },
    );

    expect(summary.succeeded, equals(1));
    expect(summary.failed, equals(1));
    expect(summary.cancelled, isFalse);

    // Verify smooth streamed progress ticks (never frozen at a single number!)
    expect(goodProgressTicks.toSet().length, greaterThanOrEqualTo(6));
    expect(goodProgressTicks.last, equals(1.0));

    expect(stagesByFile['bad-1'], contains(PrintPipelineStage.failed));
    expect(
      stagesByFile['good-1'],
      containsAllInOrder([
        PrintPipelineStage.rasterizing,
        PrintPipelineStage.encoding,
        PrintPipelineStage.sending,
        PrintPipelineStage.done,
      ]),
    );

    await jobReceived.future.timeout(const Duration(seconds: 5));
    expect(receivedJobs, hasLength(1));
    final streamText = latin1.decode(receivedJobs.first);
    expect(streamText, startsWith('\x1BE'));
    expect(streamText, contains('\x1B*b2M'));
    expect(streamText, endsWith('\x1BE'));

    // Verify history recorded both files
    final history = await PrinterSettingsService.getHistory();
    expect(history, hasLength(2));
  });

  test('sendTestPage delivers valid diagnostic PCL 5e job over TCP', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);

    final received = BytesBuilder();
    final done = Completer<void>();

    server.listen((client) {
      client.listen(
        received.add,
        onDone: () {
          if (!done.isCompleted && received.length > 0) done.complete();
        },
      );
    });

    final result = await PrintJobOrchestrator.sendTestPage(
      ip: InternetAddress.loopbackIPv4.address,
      port: server.port,
    );
    expect(result.success, isTrue);

    await done.future.timeout(const Duration(seconds: 5));
    final bytes = received.toBytes();
    expect(bytes.length, greaterThan(1000));
    final text = latin1.decode(bytes);
    expect(text, startsWith('\x1BE'));
    expect(text, contains('\x1B*t300R'));
    expect(text, contains('\x1B*b2M'));
    expect(text, endsWith('\x1BE'));
  });
}
