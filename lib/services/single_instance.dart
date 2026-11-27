import 'dart:convert';
import 'dart:io';

import 'platform_bridge.dart';

/// Windows: when a second file is double-clicked while the app is open, hand the file to the
/// running window (it opens in a new tab) instead of starting a second app.
///
/// Uses a socket bound to 127.0.0.1 only (this computer only, never the network/internet).
class SingleInstance {
  SingleInstance._();

  static const _port = 47863;
  static ServerSocket? _server;
  static void Function()? onActivate;

  /// Returns true if this is the first (primary) instance.
  static Future<bool> ensure(String? fileToOpen) async {
    try {
      _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, _port);
    } catch (_) {
      // Another instance is already running: send it the file and quit.
      try {
        final socket = await Socket.connect(InternetAddress.loopbackIPv4, _port, timeout: const Duration(seconds: 2));
        socket.write('${fileToOpen ?? ''}\n');
        await socket.flush();
        await socket.close();
        return false;
      } catch (_) {
        // Port busy for some other reason: just run normally.
        return true;
      }
    }
    _server!.listen((client) {
      client.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
        final path = line.trim();
        if (path.isNotEmpty) PlatformBridge.pushIncoming(path);
        onActivate?.call();
      }, onError: (_) {});
    }, onError: (_) {});
    return true;
  }
}
