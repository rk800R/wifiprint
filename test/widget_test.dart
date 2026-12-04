import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:wifi_printer_app/main.dart';
import 'package:wifi_printer_app/models/file_type.dart';
import 'package:wifi_printer_app/models/print_settings.dart';
import 'package:wifi_printer_app/models/queued_file.dart';
import 'package:wifi_printer_app/screens/print_queue_screen.dart';
import 'package:wifi_printer_app/screens/printer_settings_screen.dart';
import 'package:wifi_printer_app/widgets/print_preview_sheet.dart';
import 'package:wifi_printer_app/widgets/settings_panel.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('Home screen renders core actions cleanly', (tester) async {
    await tester.pumpWidget(const WifiPrinterApp());
    await tester.pump(const Duration(seconds: 4));

    expect(find.text('WiFi Printer'), findsOneWidget);
    expect(find.text('Choose files to print'), findsOneWidget);
    expect(find.text('Quick Note'), findsOneWidget);
    expect(find.text('Find Printer'), findsOneWidget);
  });

  testWidgets('PrintQueueScreen rejects unsupported DOCX safely without crashing initState', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: PrintQueueScreen(initialFilePaths: ['/tmp/resume.docx']),
      ),
    );
    // Advance past post-frame callback and initial 3s socket reachability probe
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();

    expect(find.text("Can't add this file"), findsOneWidget);
    expect(find.textContaining('resume.docx'), findsOneWidget);
    expect(find.textContaining('Word document'), findsOneWidget);
  });

  testWidgets('SettingsPanel exposes duplex binding, custom range validation, and custom scale slider', (tester) async {
    var current = PrintSettings();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              return SettingsPanel(
                settings: current,
                onChanged: (updated) => setState(() => current = updated),
              );
            },
          ),
        ),
      ),
    );

    // Duplex defaults OFF per locked product decision
    expect(current.duplex, isFalse);
    expect(find.text('Flip edge'), findsNothing);

    // Toggle Duplex ON -> reveals Long edge / Short edge selector
    await tester.tap(find.text('Off'));
    await tester.pumpAndSettle();
    expect(current.duplex, isTrue);
    expect(find.text('Flip edge'), findsOneWidget);

    // Select Custom pages -> reveals range field + live syntax error
    await tester.tap(find.text('Custom'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'abc');
    await tester.pumpAndSettle();
    expect(find.textContaining('Invalid token'), findsOneWidget);

    // Expand More settings -> chevron flips to expand_less
    await tester.scrollUntilVisible(
      find.text('More settings'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('More settings'));
    await tester.pumpAndSettle();
    expect(find.text('Fewer settings'), findsOneWidget);
    expect(find.byIcon(Icons.expand_less), findsOneWidget);

    // Default DPI is 600 per locked product decision
    expect(current.dpi, equals(600));
  });

  testWidgets('PrinterSettingsScreen shows Auto-Find, Test, Test Page, and author footer', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: PrinterSettingsScreen()),
    );
    await tester.pump();

    expect(find.text('Auto-Find Printer on Wi-Fi'), findsOneWidget);
    expect(find.text('Test Connection'), findsOneWidget);
    expect(find.text('Save Settings'), findsOneWidget);
    expect(find.text('Print Test Page'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Made by Umair Ali Arif'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Made by Umair Ali Arif'), findsOneWidget);
  });

  testWidgets('PrintPreviewSheet lets users change orientation, Fill, margins, and N-up live', (tester) async {
    final tempDir = await Directory.systemTemp.createTemp('wifiprint_preview_ui_');
    addTearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    final imgFile = File('${tempDir.path}/photo.png');
    final sample = img.Image(width: 120, height: 80, numChannels: 3);
    img.fill(sample, color: img.ColorRgb8(50, 100, 180));
    await imgFile.writeAsBytes(img.encodePng(sample));

    var liveSettings = PrintSettings();
    final qf = QueuedFile(
      id: 'p-1',
      filePath: imgFile.path,
      fileName: 'photo.png',
      fileType: kSupportedFileTypes['png']!,
      totalPageCount: 1,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PrintPreviewSheet(
            file: qf,
            initialSettings: liveSettings,
            onSettingsChanged: (updated) => liveSettings = updated,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Portrait'), findsOneWidget);
    expect(find.text('Fit'), findsOneWidget);
    expect(find.text('Fill'), findsOneWidget);

    // Toggle Portrait -> Landscape directly inside preview
    await tester.tap(find.text('Portrait'));
    await tester.pumpAndSettle();
    expect(liveSettings.layout, equals(PageLayout.landscape));
    expect(find.text('Landscape'), findsOneWidget);

    // Toggle Fit -> Fill directly inside preview
    await tester.tap(find.text('Fill'));
    await tester.pumpAndSettle();
    expect(liveSettings.scaleMode, equals(ScaleMode.fillPage));

    // Toggle margins to Edge directly inside preview
    await tester.tap(find.text('Edge'));
    await tester.pumpAndSettle();
    expect(liveSettings.margins, equals('none'));

    // Toggle N-up to 2-up directly inside preview
    await tester.tap(find.text('2-up'));
    await tester.pumpAndSettle();
    expect(liveSettings.pagesPerSheet, equals(2));
  });
}
