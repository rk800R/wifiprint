import 'dart:async';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

/// Coordinates incoming Android Share Sheet / "Open with" intents between
/// [WifiPrinterApp] and any currently open [PrintQueueScreen].
///
/// If a [PrintQueueScreen] is already mounted, newly shared files are
/// appended to its queue instead of stacking duplicate queue screens.
class SharedIntentBus {
  SharedIntentBus._();

  static void Function(List<String> filePaths)? _activeQueueHandler;

  static void registerActiveQueueHandler(
    void Function(List<String> filePaths) handler,
  ) {
    _activeQueueHandler = handler;
  }

  static void unregisterActiveQueueHandler(
    void Function(List<String> filePaths) handler,
  ) {
    if (_activeQueueHandler == handler) {
      _activeQueueHandler = null;
    }
  }

  /// Attempts to hand off [filePaths] to an already-open queue screen.
  /// Returns true if an active queue screen handled them.
  static bool dispatchToActiveQueue(List<String> filePaths) {
    final handler = _activeQueueHandler;
    if (handler == null) return false;
    handler(filePaths);
    return true;
  }

  /// Resolves a list of [SharedMediaFile]s into printable local file paths.
  ///
  /// Plain-text shares (e.g. from Notes or a browser) don't point to a file on
  /// disk — we materialize them as temporary `.txt` files so they flow through
  /// the exact same validation, preview, and printing pipeline.
  static Future<List<String>> resolveSharedFiles(
    List<SharedMediaFile> shared,
  ) async {
    final resolved = <String>[];
    for (var i = 0; i < shared.length; i++) {
      final item = shared[i];
      if (item.path.trim().isEmpty) continue;

      if (item.type == SharedMediaType.text || item.type == SharedMediaType.url) {
        // Only materialize as a text file if it isn't already an existing file path.
        if (!File(item.path).existsSync()) {
          final tempDir = await getTemporaryDirectory();
          final stamp = DateTime.now().millisecondsSinceEpoch;
          final txtFile = File('${tempDir.path}/shared_note_${stamp}_$i.txt');
          await txtFile.writeAsString(item.path);
          resolved.add(txtFile.path);
          continue;
        }
      }

      resolved.add(item.path);
    }
    return resolved;
  }
}
