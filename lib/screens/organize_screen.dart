import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';

import '../app_controller.dart';

class _PageItem {
  _PageItem(this.page) : id = _next++;
  static int _next = 0;
  final int id;
  PdfPage page;
}

/// Page tools: rotate, delete, reorder, add pages from other PDFs (merge), extract pages to a new PDF.
class OrganizeScreen extends StatefulWidget {
  const OrganizeScreen({super.key, required this.paths});

  /// The first file is the one being edited; more files are merged after it.
  final List<String> paths;
  String get path => paths.first;

  /// Returns true if the original file was overwritten (the viewer should reload).
  static Future<bool> open(BuildContext context, List<String> paths) async {
    final r = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => OrganizeScreen(paths: paths)));
    return r ?? false;
  }

  @override
  State<OrganizeScreen> createState() => _OrganizeScreenState();
}

class _OrganizeScreenState extends State<OrganizeScreen> {
  final List<PdfDocument> _docs = [];
  final List<_PageItem> _items = [];
  final Set<int> _selected = {};
  bool _loading = true;
  bool _busy = false;
  bool _changed = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final d in _docs) {
      d.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      for (final path in widget.paths) {
        final doc = await PdfDocument.openFile(path);
        _docs.add(doc);
        _items.addAll(doc.pages.map(_PageItem.new));
      }
      _changed = widget.paths.length > 1;
    } catch (e) {
      _error = 'This PDF could not be opened for editing.';
    }
    if (mounted) setState(() => _loading = false);
  }

  // ------------------------------------------------------------ actions

  void _rotate(bool clockwise) {
    setState(() {
      for (final it in _items) {
        if (_selected.contains(it.id)) it.page = clockwise ? it.page.rotatedCW90() : it.page.rotatedCCW90();
      }
      _changed = true;
    });
  }

  void _delete() {
    if (_selected.length == _items.length) {
      AppController.instance.showMessage('A PDF needs at least one page.');
      return;
    }
    setState(() {
      _items.removeWhere((it) => _selected.contains(it.id));
      _selected.clear();
      _changed = true;
    });
  }

  void _move(int fromId, int toIndex) {
    setState(() {
      final from = _items.indexWhere((e) => e.id == fromId);
      if (from < 0) return;
      final item = _items.removeAt(from);
      _items.insert(toIndex.clamp(0, _items.length), item);
      _changed = true;
    });
  }

  Future<void> _addPdfs() async {
    try {
      final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['pdf']);
      if (files.isEmpty) return;
      setState(() => _busy = true);
      for (final f in files) {
        final path = f.path;
        if (path == null) continue;
        final doc = await PdfDocument.openFile(path);
        _docs.add(doc);
        _items.addAll(doc.pages.map(_PageItem.new));
      }
      _changed = true;
    } catch (_) {
      AppController.instance.showMessage('Could not add that PDF.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<Uint8List> _build(List<PdfPage> pages) async {
    final out = await PdfDocument.createNew(sourceName: 'organize-${DateTime.now().microsecondsSinceEpoch}');
    try {
      out.pages = pages;
      return await out.encodePdf();
    } finally {
      await out.dispose();
    }
  }

  Future<void> _saveAsCopy({bool onlySelected = false}) async {
    final pages = [
      for (final it in _items)
        if (!onlySelected || _selected.contains(it.id)) it.page,
    ];
    if (pages.isEmpty) return;
    setState(() => _busy = true);
    try {
      final bytes = await _build(pages);
      final base = p.basenameWithoutExtension(widget.path);
      final saved = await FilePicker.saveFile(
        dialogTitle: onlySelected ? 'Save selected pages as new PDF' : 'Save a copy',
        fileName: onlySelected ? '$base (pages).pdf' : '$base (edited).pdf',
        mimeType: 'application/pdf',
        bytes: bytes,
      );
      if (saved != null) {
        AppController.instance.showMessage(onlySelected ? 'New PDF saved.' : 'Copy saved.');
        if (!onlySelected) _changed = false;
      }
    } catch (_) {
      AppController.instance.showMessage('Saving failed.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveOverwrite() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Save changes?'),
        content: const Text('This will replace the original file. Use "Save as copy" to keep the original.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Replace')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      final bytes = await _build([for (final it in _items) it.page]);
      // Close our copies of the file before writing over it.
      for (final d in _docs) {
        await d.dispose();
      }
      _docs.clear();
      final tmp = File('${widget.path}.tmp');
      await tmp.writeAsBytes(bytes, flush: true);
      await File(widget.path).writeAsBytes(bytes, flush: true);
      await tmp.delete();
      if (mounted) Navigator.pop(context, true);
      AppController.instance.showMessage('Saved.');
    } catch (_) {
      AppController.instance.showMessage('Could not replace the original file. Try "Save as copy".');
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirmDiscard() async {
    if (!_changed) return true;
    final r = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Discard changes?'),
        content: const Text('Your page changes have not been saved.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep editing')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Discard')),
        ],
      ),
    );
    return r == true;
  }

  // ------------------------------------------------------------ UI

  @override
  Widget build(BuildContext context) {
    final sel = _selected.isNotEmpty;
    return PopScope(
      canPop: !_changed,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmDiscard() && context.mounted) {
          _changed = false;
          Navigator.pop(context, false);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(sel ? '${_selected.length} selected' : (widget.paths.length > 1 ? 'Merge PDFs' : 'Organize pages')),
          actions: [
            IconButton(
              tooltip: _selected.length == _items.length ? 'Select none' : 'Select all',
              icon: Icon(_selected.length == _items.length ? Icons.deselect : Icons.select_all),
              onPressed: () => setState(() {
                if (_selected.length == _items.length) {
                  _selected.clear();
                } else {
                  _selected
                    ..clear()
                    ..addAll(_items.map((e) => e.id));
                }
              }),
            ),
            IconButton(tooltip: 'Add pages from other PDFs', icon: const Icon(Icons.post_add), onPressed: _busy ? null : _addPdfs),
            PopupMenuButton<String>(
              tooltip: 'Save',
              icon: const Icon(Icons.save),
              enabled: !_busy && _items.isNotEmpty,
              onSelected: (v) {
                if (v == 'save') _saveOverwrite();
                if (v == 'copy') _saveAsCopy();
              },
              itemBuilder: (c) => [
                const PopupMenuItem(value: 'copy', child: Text('Save as copy')),
                if (widget.paths.length == 1)
                  const PopupMenuItem(value: 'save', child: Text('Save (replace original)')),
              ],
            ),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(child: Text(_error!))
                : Stack(
                    children: [
                      Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.all(8),
                            child: Text(
                              'Tap pages to select them. Long-press and drag a page to move it.',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                          Expanded(child: _grid()),
                        ],
                      ),
                      if (_busy) const Positioned.fill(child: ColoredBox(color: Color(0x55000000), child: Center(child: CircularProgressIndicator()))),
                    ],
                  ),
        bottomNavigationBar: sel
            ? BottomAppBar(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _action(Icons.rotate_left, 'Rotate left', () => _rotate(false)),
                    _action(Icons.rotate_right, 'Rotate right', () => _rotate(true)),
                    _action(Icons.delete_outline, 'Delete', _delete),
                    _action(Icons.call_split, 'Extract', () => _saveAsCopy(onlySelected: true)),
                  ],
                ),
              )
            : null,
      ),
    );
  }

  Widget _action(IconData icon, String label, VoidCallback onTap) {
    return InkWell(
      onTap: _busy ? null : onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Column(mainAxisSize: MainAxisSize.min, children: [Icon(icon), Text(label, style: const TextStyle(fontSize: 12))]),
      ),
    );
  }

  Widget _grid() {
    return GridView.builder(
      padding: const EdgeInsets.all(8),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 160, childAspectRatio: 0.68),
      itemCount: _items.length,
      itemBuilder: (c, i) {
        final it = _items[i];
        final selected = _selected.contains(it.id);
        final thumb = _thumb(it, selected, i + 1);
        return DragTarget<int>(
          onWillAcceptWithDetails: (d) => d.data != it.id,
          onAcceptWithDetails: (d) => _move(d.data, i),
          builder: (context, candidates, rejected) => Container(
            decoration: BoxDecoration(
              border: candidates.isNotEmpty ? Border(left: BorderSide(color: Theme.of(context).colorScheme.primary, width: 4)) : null,
            ),
            child: LongPressDraggable<int>(
              data: it.id,
              feedback: SizedBox(width: 110, height: 150, child: Opacity(opacity: 0.8, child: thumb)),
              childWhenDragging: Opacity(opacity: 0.3, child: thumb),
              child: GestureDetector(
                onTap: () => setState(() => selected ? _selected.remove(it.id) : _selected.add(it.id)),
                child: thumb,
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _thumb(_PageItem it, bool selected, int number) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(6),
      child: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      border: Border.all(color: selected ? scheme.primary : Colors.black26, width: selected ? 3 : 1),
                    ),
                    child: PdfPageView(
                      document: it.page.document,
                      pageNumber: it.page.pageNumber,
                      rotationOverride: it.page.rotation,
                      maximumDpi: 60,
                    ),
                  ),
                ),
                if (selected)
                  Positioned(right: 4, top: 4, child: Icon(Icons.check_circle, color: scheme.primary)),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Text('$number'),
        ],
      ),
    );
  }
}
