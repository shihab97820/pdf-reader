import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'screens/reader_screen.dart';
import 'services/doc_types.dart';
import 'services/store.dart';

final navigatorKey = GlobalKey<NavigatorState>();
final scaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();

bool get isDesktop => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

class OpenDoc {
  OpenDoc(this.path) : id = _next++;
  static int _next = 0;
  final int id;
  final String path;
  final GlobalKey<ReaderScreenState> key = GlobalKey<ReaderScreenState>();
  String get name => p.basename(path);
}

/// Opens documents. On the PC they become tabs; on the phone a new screen is pushed.
class AppController extends ChangeNotifier {
  AppController._();
  static final AppController instance = AppController._();

  final List<OpenDoc> tabs = [];

  /// 0 = Home tab, 1.. = document tabs (desktop only).
  int activeIndex = 0;

  OpenDoc? get activeDoc => activeIndex > 0 && activeIndex <= tabs.length ? tabs[activeIndex - 1] : null;

  void showMessage(String text) {
    scaffoldMessengerKey.currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> open(String path) async {
    if (!File(path).existsSync()) {
      showMessage('This file could not be found. It may have been moved or deleted.');
      return;
    }
    final kind = docKindOf(path);
    if (kind != DocKind.pdf) {
      final ctx = navigatorKey.currentContext;
      if (ctx != null) {
        await showDialog<void>(
          context: ctx,
          builder: (c) => AlertDialog(
            title: Text('${kind.label} files'),
            content: Text(
              kind == DocKind.other
                  ? 'This file type is not supported.'
                  : 'Viewing ${kind.label} files is coming in a later update. For now only PDF files can be opened.',
            ),
            actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
          ),
        );
      }
      return;
    }
    Store.instance.addRecent(path, p.basename(path));

    if (isDesktop) {
      final existing = tabs.indexWhere((t) => t.path == path);
      if (existing >= 0) {
        activeIndex = existing + 1;
      } else {
        tabs.add(OpenDoc(path));
        activeIndex = tabs.length;
      }
      notifyListeners();
    } else {
      final nav = navigatorKey.currentState;
      if (nav == null) return;
      // If the same file is already on top, do nothing; otherwise go back to home and open it.
      nav.popUntil((r) => r.isFirst);
      final doc = OpenDoc(path);
      await nav.push(MaterialPageRoute<void>(builder: (_) => ReaderScreen(key: doc.key, path: path)));
    }
  }

  void selectTab(int index) {
    activeIndex = index.clamp(0, tabs.length);
    notifyListeners();
  }

  void closeTab(int tabIndex) {
    if (tabIndex < 0 || tabIndex >= tabs.length) return;
    tabs.removeAt(tabIndex);
    if (activeIndex > tabs.length) activeIndex = tabs.length;
    if (activeIndex == tabIndex + 1 && activeIndex > tabs.length) activeIndex = tabs.length;
    notifyListeners();
  }

  void closeActiveTab() {
    if (activeIndex > 0) closeTab(activeIndex - 1);
  }

  void nextTab(int delta) {
    final count = tabs.length + 1;
    activeIndex = (activeIndex + delta) % count;
    if (activeIndex < 0) activeIndex += count;
    notifyListeners();
  }
}
