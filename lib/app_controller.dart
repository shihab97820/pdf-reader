import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'office/office_screen.dart';
import 'screens/reader_screen.dart';
import 'services/doc_source.dart';
import 'services/doc_types.dart';
import 'services/downloads.dart';
import 'services/platform_info.dart';

export 'services/platform_info.dart' show isDesktop, isWeb, isAndroid, isWindows, showInExplorer;
import 'services/store.dart';

final navigatorKey = GlobalKey<NavigatorState>();
final scaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();


class OpenDoc {
  OpenDoc(this.path) : id = _next++;
  static int _next = 0;
  final int id;
  final String path;
  final GlobalKey key = GlobalKey();
  String get name => p.basename(path);
  DocKind get kind => docKindOf(path);

  Widget buildScreen() => kind == DocKind.pdf ? ReaderScreen(key: key, path: path) : OfficeScreen(key: key, path: path);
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

  /// Short "Saved to Downloads" message with Open and Share buttons.
  void showSavedFiles(List<SavedFile> files) {
    if (files.isEmpty) return;
    final first = files.first;
    final text = files.length == 1 ? 'Saved to Downloads: ${first.name}' : '${files.length} images saved to Downloads';
    final messenger = scaffoldMessengerKey.currentState;
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 6),
          behavior: SnackBarBehavior.floating,
          content: Row(
            children: [
              Expanded(child: Text(text, maxLines: 2, overflow: TextOverflow.ellipsis)),
              if (Downloads.canOpen(first))
                TextButton(
                  onPressed: () {
                    messenger.hideCurrentSnackBar();
                    _openSaved(first);
                  },
                  child: const Text('Open'),
                ),
              TextButton(
                onPressed: () async {
                  messenger.hideCurrentSnackBar();
                  try {
                    await Downloads.share(files);
                  } catch (_) {
                    showMessage('Sharing is not available here.');
                  }
                },
                child: const Text('Share'),
              ),
            ],
          ),
        ),
      );
  }

  Future<void> _openSaved(SavedFile f) async {
    if (f.isPdf) {
      final path = f.localPath ?? (f.bytes != null ? DocSource.addWebFile(f.name, f.bytes!) : null);
      if (path != null) await open(path);
      return;
    }
    await Downloads.openWithSystem(f);
  }

  Future<void> open(String path) async {
    if (!DocSource.exists(path)) {
      showMessage('This file could not be found. It may have been moved or deleted.');
      return;
    }
    final kind = docKindOf(path);
    if (kind == DocKind.other) {
      showMessage('This file type is not supported. PDF Reader opens PDF, DOCX, XLSX and PPTX files.');
      return;
    }
    if (!isWeb) Store.instance.addRecent(path, p.basename(path));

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
      await nav.push(MaterialPageRoute<void>(builder: (_) => doc.buildScreen()));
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
