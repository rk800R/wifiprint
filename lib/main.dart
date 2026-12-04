import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';
import 'screens/home_screen.dart';
import 'screens/print_queue_screen.dart';
import 'services/shared_intent_bus.dart';
import 'widgets/neumorphic_ui.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const WifiPrinterApp());
}

class WifiPrinterApp extends StatefulWidget {
  const WifiPrinterApp({super.key});

  @override
  State<WifiPrinterApp> createState() => _WifiPrinterAppState();
}

class _WifiPrinterAppState extends State<WifiPrinterApp> {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  StreamSubscription<List<SharedMediaFile>>? _mediaSub;

  @override
  void initState() {
    super.initState();
    _initShareListeners();
  }

  void _initShareListeners() {
    if (kIsWeb) return;

    // Handle files shared when the app is cold-started via Share / Open With.
    ReceiveSharingIntent.instance.getInitialMedia().then((files) async {
      if (files.isNotEmpty) {
        await _handleSharedFiles(files);
        try {
          await ReceiveSharingIntent.instance.reset();
        } on MissingPluginException {
          // Ignore on platforms/tests without the plugin registered.
        }
      }
    }).catchError((Object _) {
      // Ignore MissingPluginException in widget tests / desktop runs.
    });

    // Handle files shared while the app is already running (warm start).
    try {
      _mediaSub = ReceiveSharingIntent.instance.getMediaStream().listen(
        (files) async {
          if (files.isNotEmpty) {
            await _handleSharedFiles(files);
            try {
              await ReceiveSharingIntent.instance.reset();
            } on MissingPluginException {
              // Ignore
            }
          }
        },
        onError: (Object _) {
          // Ignore stream errors on unsupported platforms.
        },
      );
    } on MissingPluginException {
      // Ignore on desktop / test environments.
    }
  }

  Future<void> _handleSharedFiles(List<SharedMediaFile> files) async {
    final filePaths = await SharedIntentBus.resolveSharedFiles(files);
    if (filePaths.isEmpty || !mounted) return;

    // Wait until the first frame / NavigatorState is ready (cold start safety).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (SharedIntentBus.dispatchToActiveQueue(filePaths)) {
        return;
      }
      _navigatorKey.currentState?.push(
        MaterialPageRoute(
          builder: (_) => PrintQueueScreen(initialFilePaths: filePaths),
        ),
      );
    });
  }

  @override
  void dispose() {
    _mediaSub?.cancel();
    super.dispose();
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
        appBarTheme: const AppBarTheme(
          backgroundColor: kNeuBackground,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          foregroundColor: Color(0xFF2B2D38),
        ),
        textTheme: const TextTheme(
          bodyMedium: TextStyle(color: Color(0xFF3A3D4A)),
        ),
      ),
      home: const HomeScreen(),
    );
  }
}
