import 'dart:io' show Platform, Process;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart' show WidgetsBinding;

/// Safe platform checks that also work in the web (browser) preview.
bool get isWeb => kIsWeb;
bool get isAndroid => !kIsWeb && Platform.isAndroid;
bool get isWindows => !kIsWeb && Platform.isWindows;

/// Opens Windows Explorer with the file selected.
void showInExplorer(String path) {
  if (isWindows) Process.run('explorer.exe', ['/select,', path]);
}

bool? _webWide;

/// PC layout (toolbar on top, tabs, side panel). In the browser this depends on the window width.
bool get isDesktop {
  if (kIsWeb) {
    if (_webWide == null) {
      final views = WidgetsBinding.instance.platformDispatcher.views;
      if (views.isEmpty) return true;
      final v = views.first;
      _webWide = v.physicalSize.width / v.devicePixelRatio >= 720;
    }
    return _webWide!;
  }
  return Platform.isWindows || Platform.isLinux || Platform.isMacOS;
}
