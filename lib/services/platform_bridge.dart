import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

/// Talks to the Android side (MainActivity.kt):
///  * files opened from other apps ("Open with"),
///  * "All files access" permission for scanning the phone.
class PlatformBridge {
  PlatformBridge._();

  static const _channel = MethodChannel('pdfreader/intent');
  static final _incoming = StreamController<String>.broadcast();

  /// Files that arrive while the app is already running.
  static Stream<String> get incomingFiles => _incoming.stream;

  static void init() {
    if (!Platform.isAndroid) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'openFile' && call.arguments is String) {
        _incoming.add(call.arguments as String);
      }
      return null;
    });
  }

  /// The file the app was launched with (null if launched normally).
  static Future<String?> initialFile() async {
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>('getInitialFile');
    } catch (_) {
      return null;
    }
  }

  /// Also used by the Windows single-instance listener.
  static void pushIncoming(String path) => _incoming.add(path);

  static Future<bool> hasAllFilesAccess() async {
    if (!Platform.isAndroid) return true;
    try {
      return await _channel.invokeMethod<bool>('hasAllFilesAccess') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> requestAllFilesAccess() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('requestAllFilesAccess');
    } catch (_) {}
  }
}
