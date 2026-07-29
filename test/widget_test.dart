import 'package:flutter_test/flutter_test.dart';

import 'package:wifi_printer_app/main.dart';

void main() {
  testWidgets('App renders home screen', (WidgetTester tester) async {
    await tester.pumpWidget(const WifiPrinterApp());

    // Verify the app title is shown.
    expect(find.text('WiFi Printer'), findsOneWidget);
    expect(find.text('Choose a file to print'), findsOneWidget);
  });
}