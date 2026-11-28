import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import '../app_controller.dart';
import 'annotation.dart';
import 'edit_controller.dart';

typedef PagePointCallback = void Function(PdfPage page, Offset normalized);
typedef PageRectCallback = void Function(PdfPage page, Rect normalized);

/// Drawn on top of every page: shows the edits and handles the editing gestures.
class EditPageOverlay extends StatefulWidget {
  const EditPageOverlay({
    super.key,
    required this.edit,
    required this.page,
    required this.onNote,
    required this.onTextBox,
    required this.onSignature,
    required this.onWordTap,
  });

  final EditController edit;
  final PdfPage page;
  final PagePointCallback onNote;
  final PageRectCallback onTextBox;
  final PagePointCallback onSignature;

  /// "Edit text" tool: a tap on the page (find the word under the finger).
  final PagePointCallback onWordTap;

  @override
  State<EditPageOverlay> createState() => _EditPageOverlayState();
}

class _EditPageOverlayState extends State<EditPageOverlay> {
  Annot? _ink;
  Offset? _dragStart;
  Rect? _dragRect;
  bool _moving = false;
  bool _resizing = false;

  EditController get edit => widget.edit;
  int get pageNo => widget.page.pageNumber;

  Offset _norm(Offset local, Size size) =>
      Offset((local.dx / size.width).clamp(0.0, 1.0), (local.dy / size.height).clamp(0.0, 1.0));

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, cons) {
        final size = cons.biggest;
        return ListenableBuilder(
          listenable: edit,
          builder: (context, _) {
            final children = <Widget>[
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: _AnnotPainter(edit, pageNo, _dragRect),
                  ),
                ),
              ),
            ];
            if (edit.active) {
              children.add(Positioned.fill(child: _gestureLayer(size)));
              final sel = edit.selected;
              if (sel != null && sel.page == pageNo && edit.tool == EditTool.select) {
                children.addAll(_selectionHandles(sel, size));
              }
              final word = edit.wordSelection;
              if (word != null && word.$1 == pageNo && edit.tool == EditTool.text) {
                children.addAll(_wordChip(word.$2, size));
              }
            }
            return Stack(children: children);
          },
        );
      },
    );
  }

  Widget _gestureLayer(Size size) {
    switch (edit.tool) {
      case EditTool.pen:
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (d) {
            final a = Annot(
              type: AnnotType.ink,
              page: pageNo,
              color: edit.penColor,
              strokeWidth: edit.penWidth,
              strokes: [
                [_norm(d.localPosition, size)],
              ],
            );
            _ink = a;
            edit.add([a]);
          },
          onPanUpdate: (d) {
            _ink?.strokes.last.add(_norm(d.localPosition, size));
            edit.changed();
          },
          onPanEnd: (_) => _ink = null,
        );
      case EditTool.text:
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) => widget.onWordTap(widget.page, _norm(d.localPosition, size)),
          onPanStart: (d) => setState(() {
            _dragStart = _norm(d.localPosition, size);
            _dragRect = Rect.fromPoints(_dragStart!, _dragStart!);
          }),
          onPanUpdate: (d) => setState(() => _dragRect = Rect.fromPoints(_dragStart!, _norm(d.localPosition, size))),
          onPanEnd: (_) {
            final r = _dragRect;
            setState(() {
              _dragRect = null;
              _dragStart = null;
            });
            if (r != null && r.width > 0.01 && r.height > 0.005) {
              edit.clearWord();
              widget.onTextBox(widget.page, r);
            }
          },
        );
      case EditTool.note:
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTapUp: (d) => widget.onNote(widget.page, _norm(d.localPosition, size)),
        );
      case EditTool.signature:
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTapUp: (d) => widget.onSignature(widget.page, _norm(d.localPosition, size)),
        );
      case EditTool.eraser:
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTapUp: (d) {
            final a = edit.hitTest(pageNo, _norm(d.localPosition, size));
            if (a != null) edit.remove(a);
          },
        );
      case EditTool.select:
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTapUp: (d) => edit.select(edit.hitTest(pageNo, _norm(d.localPosition, size))),
        );
    }
  }

  /// Blue box around the tapped word with a small "Edit" button next to it.
  List<Widget> _wordChip(Rect n, Size size) {
    final r = Rect.fromLTRB(n.left * size.width, n.top * size.height, n.right * size.width, n.bottom * size.height).inflate(2);
    final chipLeft = (r.right + 6 + 64 > size.width) ? (r.left - 70).clamp(0.0, size.width) : r.right + 6;
    return [
      Positioned.fromRect(
        rect: r,
        child: IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: const Color(0x332196F3),
              border: Border.all(color: Colors.blue, width: 1.5),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
      ),
      Positioned(
        left: chipLeft.toDouble(),
        top: (r.center.dy - 15).clamp(0.0, size.height),
        child: Material(
          color: Colors.blue,
          elevation: 3,
          borderRadius: BorderRadius.circular(15),
          child: InkWell(
            borderRadius: BorderRadius.circular(15),
            onTap: () {
              edit.clearWord();
              widget.onTextBox(widget.page, n);
            },
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.edit, size: 14, color: Colors.white),
                  SizedBox(width: 4),
                  Text('Edit', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
                ],
              ),
            ),
          ),
        ),
      ),
    ];
  }

  List<Widget> _selectionHandles(Annot a, Size size) {
    final b = boundsOf(a);
    final rect = Rect.fromLTRB(b.left * size.width, b.top * size.height, b.right * size.width, b.bottom * size.height)
        .inflate(4);
    final resizable = a.type == AnnotType.image || a.type == AnnotType.note;
    return [
      Positioned.fromRect(
        rect: rect,
        child: MouseRegion(
          cursor: SystemMouseCursors.move,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: (_) => _moving = true,
            onPanUpdate: (d) {
              if (!_moving) return;
              edit.moveGroup(a, Offset(d.delta.dx / size.width, d.delta.dy / size.height));
            },
            onPanEnd: (_) => _moving = false,
          ),
        ),
      ),
      if (resizable)
        Positioned(
          left: rect.right - 12,
          top: rect.bottom - 12,
          width: 24,
          height: 24,
          child: MouseRegion(
            cursor: SystemMouseCursors.resizeDownRight,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: (_) => _resizing = true,
              onPanUpdate: (d) {
                if (!_resizing) return;
                final box = a.box;
                final aspect = box.height / (box.width == 0 ? 1 : box.width);
                final nw = (box.width + d.delta.dx / size.width).clamp(0.02, 1.0);
                a.box = Rect.fromLTWH(box.left, box.top, nw, nw * aspect);
                edit.changed();
              },
              onPanEnd: (_) => _resizing = false,
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.blue,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2),
                ),
              ),
            ),
          ),
        ),
      Positioned(
        left: rect.right - 12,
        top: rect.top - 28,
        child: Material(
          color: Colors.red,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () => edit.remove(a),
            child: const Padding(padding: EdgeInsets.all(4), child: Icon(Icons.close, size: 16, color: Colors.white)),
          ),
        ),
      ),
    ];
  }
}

class _AnnotPainter extends CustomPainter {
  _AnnotPainter(this.edit, this.page, this.dragRect);
  final EditController edit;
  final int page;
  final Rect? dragRect;

  @override
  void paint(Canvas canvas, Size size) {
    final pageRect = Offset.zero & size;
    paintAnnots(canvas, pageRect, edit.forPage(page), selected: edit.tool == EditTool.select ? edit.selected : null);
    final d = dragRect;
    if (d != null) {
      final r = Rect.fromLTRB(d.left * size.width, d.top * size.height, d.right * size.width, d.bottom * size.height);
      canvas.drawRect(r, Paint()..color = const Color(0x332196F3));
      canvas.drawRect(
        r,
        Paint()
          ..color = Colors.blue
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _AnnotPainter old) => true;
}

/// The bar of editing tools.
class EditToolbar extends StatelessWidget {
  const EditToolbar({
    super.key,
    required this.edit,
    required this.onMark,
    required this.onPickSignature,
    required this.onSave,
    required this.onSaveCopy,
    required this.onDone,
    this.compact = false,
  });

  final EditController edit;
  final void Function(AnnotType type) onMark;
  final VoidCallback onPickSignature;
  final VoidCallback onSave;
  final VoidCallback onSaveCopy;
  final VoidCallback onDone;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: edit,
      builder: (context, _) {
        final scheme = Theme.of(context).colorScheme;
        Widget tool(EditTool t, IconData icon, String label, {VoidCallback? onTap}) {
          final selected = edit.tool == t;
          return _ToolButton(
            icon: icon,
            label: label,
            selected: selected,
            onTap: onTap ?? () => edit.setTool(selected ? EditTool.select : t),
          );
        }

        return Material(
          color: scheme.surfaceContainerHigh,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: [
                _ToolButton(icon: Icons.check, label: 'Done', onTap: onDone),
                const _Sep(),
                tool(EditTool.select, Icons.near_me_outlined, 'Select'),
                _ToolButton(icon: Icons.border_color, label: 'Highlight', onTap: () => onMark(AnnotType.highlight)),
                _ToolButton(icon: Icons.format_underlined, label: 'Underline', onTap: () => onMark(AnnotType.underline)),
                _ToolButton(icon: Icons.format_strikethrough, label: 'Strike', onTap: () => onMark(AnnotType.strikeout)),
                tool(EditTool.pen, Icons.draw_outlined, 'Pen'),
                tool(EditTool.note, Icons.sticky_note_2_outlined, 'Note'),
                tool(EditTool.text, Icons.text_fields, 'Edit text', onTap: () {
                  if (edit.tool == EditTool.text) {
                    edit.setTool(EditTool.select);
                    return;
                  }
                  edit.setTool(EditTool.text);
                  AppController.instance.showMessage('Tap a word to edit it, or drag a box over the text.');
                }),
                tool(EditTool.signature, Icons.gesture, 'Sign', onTap: onPickSignature),
                tool(EditTool.eraser, Icons.auto_fix_normal, 'Erase'),
                const _Sep(),
                if (edit.tool == EditTool.pen) ...[
                  for (final c in const [Color(0xFFD32F2F), Color(0xFF1565C0), Color(0xFF2E7D32), Color(0xFF000000)])
                    IconButton(
                      tooltip: 'Pen color',
                      icon: Icon(edit.penColor == c ? Icons.radio_button_checked : Icons.circle, color: c),
                      onPressed: () {
                        edit.penColor = c;
                        edit.changed();
                      },
                    ),
                  PopupMenuButton<double>(
                    tooltip: 'Pen size',
                    icon: const Icon(Icons.line_weight),
                    onSelected: (v) {
                      edit.penWidth = v;
                      edit.changed();
                    },
                    itemBuilder: (c) => const [
                      PopupMenuItem(value: 0.002, child: Text('Thin')),
                      PopupMenuItem(value: 0.004, child: Text('Medium')),
                      PopupMenuItem(value: 0.008, child: Text('Thick')),
                    ],
                  ),
                  const _Sep(),
                ],
                PopupMenuButton<Color>(
                  tooltip: 'Highlight color',
                  icon: Icon(Icons.palette_outlined, color: edit.markColor),
                  onSelected: (c) {
                    edit.markColor = c;
                    edit.changed();
                  },
                  itemBuilder: (c) => [
                    for (final (name, color) in const [
                      ('Yellow', Color(0xFFFFEB3B)),
                      ('Green', Color(0xFF76FF03)),
                      ('Blue', Color(0xFF40C4FF)),
                      ('Pink', Color(0xFFFF80AB)),
                    ])
                      PopupMenuItem(
                        value: color,
                        child: Row(children: [Icon(Icons.circle, color: color), const SizedBox(width: 8), Text(name)]),
                      ),
                  ],
                ),
                _ToolButton(icon: Icons.undo, label: 'Undo', onTap: edit.dirty ? edit.undo : null),
                _ToolButton(icon: Icons.save, label: 'Save', onTap: edit.dirty ? onSave : null),
                _ToolButton(icon: Icons.save_as, label: 'Save copy', onTap: edit.dirty ? onSaveCopy : null),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Sep extends StatelessWidget {
  const _Sep();
  @override
  Widget build(BuildContext context) => const SizedBox(height: 32, child: VerticalDivider(width: 12));
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({required this.icon, required this.label, this.onTap, this.selected = false});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = onTap == null ? scheme.onSurface.withValues(alpha: 0.38) : (selected ? scheme.onPrimary : scheme.onSurface);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
      child: Material(
        color: selected ? scheme.primary : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 20, color: fg),
                Text(label, style: TextStyle(fontSize: 11, color: fg)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
