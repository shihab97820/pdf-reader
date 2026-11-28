import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'annotation.dart';

enum EditTool { select, pen, note, text, signature, eraser }

extension EditToolUi on EditTool {
  /// Tools that use dragging on the page (the page cannot be scrolled with one finger then).
  bool get usesDrag => this == EditTool.pen || this == EditTool.text;
}

/// Holds the unsaved edits of one open PDF.
class EditController extends ChangeNotifier {
  bool active = false;
  EditTool tool = EditTool.select;
  final List<Annot> annots = [];
  final Map<Annot, int> _groups = {};
  int _group = 0;
  Annot? selected;

  Color penColor = const Color(0xFFD32F2F);
  double penWidth = 0.004;
  Color markColor = const Color(0xFFFFEB3B);
  Color lineColor = const Color(0xFFD32F2F);

  /// "Edit text" tool: the word the user tapped (page number + normalized box), waiting for "Edit".
  (int, Rect)? wordSelection;

  void selectWord(int page, Rect box) {
    wordSelection = (page, box);
    notifyListeners();
  }

  void clearWord() {
    if (wordSelection == null) return;
    wordSelection = null;
    notifyListeners();
  }

  Uint8List? signaturePng;
  ui.Image? signatureImage;

  bool get dirty => annots.isNotEmpty;

  Iterable<Annot> forPage(int page) => annots.where((a) => a.page == page);

  void setActive(bool v) {
    active = v;
    if (!v) {
      tool = EditTool.select;
      selected = null;
    }
    notifyListeners();
  }

  void setTool(EditTool t) {
    tool = t;
    selected = null;
    wordSelection = null;
    notifyListeners();
  }

  /// Adds annotations as one undo step.
  void add(List<Annot> list) {
    if (list.isEmpty) return;
    _group++;
    for (final a in list) {
      _groups[a] = _group;
    }
    annots.addAll(list);
    notifyListeners();
  }

  void undo() {
    if (annots.isEmpty) return;
    final g = _groups[annots.last];
    annots.removeWhere((a) => _groups[a] == g);
    _groups.removeWhere((a, _) => !annots.contains(a));
    if (selected != null && !annots.contains(selected)) selected = null;
    notifyListeners();
  }

  void remove(Annot a) {
    final g = _groups[a];
    // Removing text replacement removes its white box too.
    annots.removeWhere((x) => identical(x, a) || (g != null && _groups[x] == g));
    _groups.removeWhere((x, _) => !annots.contains(x));
    if (identical(selected, a) || (selected != null && !annots.contains(selected))) selected = null;
    notifyListeners();
  }

  void clear() {
    annots.clear();
    _groups.clear();
    selected = null;
    notifyListeners();
  }

  void select(Annot? a) {
    selected = a;
    notifyListeners();
  }

  /// Moves an annotation together with the others in the same step (e.g. white box + new text).
  void moveGroup(Annot a, Offset d) {
    final g = _groups[a];
    for (final x in annots) {
      if (identical(x, a) || (g != null && _groups[x] == g)) moveAnnot(x, d);
    }
    notifyListeners();
  }

  void changed() => notifyListeners();

  /// Topmost annotation at a normalized point.
  Annot? hitTest(int page, Offset n) {
    for (final a in annots.reversed) {
      if (a.page != page) continue;
      if (a.type == AnnotType.image && a.png == null) continue; // white boxes are not selectable alone
      final b = boundsOf(a).inflate(0.012);
      if (b.contains(n)) return a;
    }
    return null;
  }
}
