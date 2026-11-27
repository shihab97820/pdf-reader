import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../services/file_actions.dart';
import 'home_screen.dart';
import '../office/office_screen.dart';
import '../services/doc_types.dart';
import 'reader_screen.dart';

/// PC layout: a tab strip (Home + one tab per open file) and keyboard shortcuts.
class DesktopShell extends StatefulWidget {
  const DesktopShell({super.key});

  @override
  State<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends State<DesktopShell> {
  final app = AppController.instance;

  @override
  void initState() {
    super.initState();
    app.addListener(_changed);
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    app.removeListener(_changed);
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    // Ignore shortcuts while a dialog is open.
    if (ModalRoute.of(context)?.isCurrent == false) return false;
    final kb = HardwareKeyboard.instance;
    if (!kb.isControlPressed) return false;
    final key = event.logicalKey;
    final state = app.activeDoc?.key.currentState;
    final reader = state is ReaderScreenState ? state : null;
    final office = state is OfficeScreenState ? state : null;
    if (key == LogicalKeyboardKey.keyO) {
      pickAndOpenFiles();
      return true;
    }
    if (key == LogicalKeyboardKey.tab) {
      app.nextTab(kb.isShiftPressed ? -1 : 1);
      return true;
    }
    if (key == LogicalKeyboardKey.keyW) {
      if (app.activeIndex > 0) _close(app.activeIndex - 1);
      return true;
    }
    if (office != null) {
      if (key == LogicalKeyboardKey.keyF) {
        office.openSearch();
        return true;
      }
      if (key == LogicalKeyboardKey.keyP) {
        office.printDoc();
        return true;
      }
      if (key == LogicalKeyboardKey.keyS) {
        office.saveCopy();
        return true;
      }
      if (key == LogicalKeyboardKey.equal || key == LogicalKeyboardKey.numpadAdd) {
        office.zoomIn();
        return true;
      }
      if (key == LogicalKeyboardKey.minus || key == LogicalKeyboardKey.numpadSubtract) {
        office.zoomOut();
        return true;
      }
      return false;
    }
    if (reader == null) return false;
    if (key == LogicalKeyboardKey.keyF) {
      reader.openSearch();
      return true;
    }
    if (key == LogicalKeyboardKey.keyP) {
      reader.printDoc();
      return true;
    }
    if (key == LogicalKeyboardKey.keyS) {
      if (reader.edit.dirty) {
        reader.saveEdits(asCopy: kb.isShiftPressed);
      } else {
        reader.saveCopy();
      }
      return true;
    }
    if (key == LogicalKeyboardKey.keyZ) {
      if (FocusManager.instance.primaryFocus?.context?.widget is EditableText) return false;
      reader.edit.undo();
      return true;
    }
    if (key == LogicalKeyboardKey.keyG) {
      reader.goToPageDialog();
      return true;
    }
    if (key == LogicalKeyboardKey.equal || key == LogicalKeyboardKey.numpadAdd) {
      reader.zoomIn();
      return true;
    }
    if (key == LogicalKeyboardKey.minus || key == LogicalKeyboardKey.numpadSubtract) {
      reader.zoomOut();
      return true;
    }
    return false;
  }

  Future<void> _close(int tabIndex) async {
    if (tabIndex < 0 || tabIndex >= app.tabs.length) return;
    final doc = app.tabs[tabIndex];
    final st = doc.key.currentState;
    if (st is ReaderScreenState && st.edit.dirty) {
      app.selectTab(tabIndex + 1);
      if (!await st.confirmClose()) return;
    }
    app.closeTab(app.tabs.indexOf(doc));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: Column(
        children: [
          Material(
            color: scheme.surfaceContainerHighest,
            child: SizedBox(
              height: 40,
              child: Row(
                children: [
                  Expanded(
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        _tab(
                          index: 0,
                          icon: Icons.home_outlined,
                          label: 'Home',
                          onClose: null,
                        ),
                        for (var i = 0; i < app.tabs.length; i++)
                          _tab(
                            index: i + 1,
                            icon: app.tabs[i].kind.icon,
                            iconColor: app.tabs[i].kind.color,
                            label: app.tabs[i].name,
                            onClose: () => _close(i),
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Open file (Ctrl+O)',
                    icon: const Icon(Icons.add),
                    onPressed: pickAndOpenFiles,
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: IndexedStack(
              index: app.activeIndex,
              children: [
                const HomeScreen(),
                for (final doc in app.tabs) doc.buildScreen(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _tab({required int index, required IconData icon, required String label, VoidCallback? onClose, Color? iconColor}) {
    final scheme = Theme.of(context).colorScheme;
    final active = app.activeIndex == index;
    return Tooltip(
      message: label,
      waitDuration: const Duration(milliseconds: 600),
      child: InkWell(
        onTap: () => app.selectTab(index),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 220),
          padding: const EdgeInsets.only(left: 12, right: 4),
          decoration: BoxDecoration(
            color: active ? scheme.surface : Colors.transparent,
            border: Border(
              top: BorderSide(color: active ? scheme.primary : Colors.transparent, width: 2),
              right: BorderSide(color: scheme.outlineVariant),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: iconColor),
              const SizedBox(width: 6),
              Flexible(child: Text(label, overflow: TextOverflow.ellipsis, maxLines: 1)),
              if (onClose != null)
                IconButton(
                  tooltip: 'Close (Ctrl+W)',
                  iconSize: 16,
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close),
                  onPressed: onClose,
                )
              else
                const SizedBox(width: 8),
            ],
          ),
        ),
      ),
    );
  }
}
