import 'package:flutter/material.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';
import 'screens/home_screen.dart';
import 'screens/print_queue_screen.dart';
import 'widgets/neumorphic_ui.dart';

void main() {
  runApp(const WifiPrinterApp());
}

class WifiPrinterApp extends StatefulWidget {
  const WifiPrinterApp({super.key});

  @override
  State<WifiPrinterApp> createState() => _WifiPrinterAppState();
}

class _WifiPrinterAppState extends State<WifiPrinterApp> {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();

    // Handle files shared when the app is opened (cold start)
    ReceiveSharingIntent.instance.getInitialMedia().then((List<SharedMediaFile> files) {
      if (files.isNotEmpty) {
        _handleSharedFiles(files);
      }
      ReceiveSharingIntent.instance.reset();
    });

    // Handle files shared when the app is already running (warm start)
    ReceiveSharingIntent.instance.getMediaStream().listen((List<SharedMediaFile> files) {
      if (files.isNotEmpty) {
        _handleSharedFiles(files);
      }
      ReceiveSharingIntent.instance.reset();
    });
  }

  void _handleSharedFiles(List<SharedMediaFile> files) {
    final filePaths = files.map((f) => f.path).toList();
    _navigatorKey.currentState?.push(
      MaterialPageRoute(
        builder: (_) => PrintQueueScreen(initialFilePaths: filePaths),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'WiFi Printer',
      debugShowCheckedModeBanner: false,
      navigatorKey: _navigatorKey,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: kNeuBackground,
        colorScheme: ColorScheme.fromSeed(
          seedColor: Palette.purple,
          surface: kNeuBackground,
        ),
        textTheme: const TextTheme(
          bodyMedium: TextStyle(color: Colors.black54),
        ),
      ),
      home: const HomeScreen(),
    );
  }
}