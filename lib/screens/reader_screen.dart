import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../app_controller.dart';
import '../editing/annotation.dart';
import '../editing/edit_controller.dart';
import '../editing/edit_overlay.dart';
import '../editing/page_export.dart';
import '../editing/pdf_writer.dart';
import '../services/downloads.dart';
import '../editing/replace_text_dialog.dart';
import '../editing/signature_pad.dart';
import '../editing/text_render.dart';
import '../services/store.dart';
import '../services/bijoy.dart';
import '../services/doc_source.dart';
import '../widgets/grid_pages_layout.dart';
import 'bijoy_screen.dart';
import 'organize_screen.dart';
import 'print_dialog.dart';

/// Inverts colors for night reading.
const _invertMatrix = <double>[
  -1, 0, 0, 0, 255, //
  0, -1, 0, 0, 255, //
  0, 0, -1, 0, 255, //
  0, 0, 0, 1, 0, //
];

class ReaderScreen extends StatefulWidget {
  const ReaderScreen({super.key, required this.path});
  final String path;

  @override
  State<ReaderScreen> createState() => ReaderScreenState();
}

class ReaderScreenState extends State<ReaderScreen> {
  final store = Store.instance;
  final controller = PdfViewerController();
  late PdfDocumentRef docRef;
  int _version = 0;
  PdfTextSearcher? searcher;
  final edit = EditController();

  /// Pages ticked in the thumbnail list (null = not selecting).
  final pageSelection = ValueNotifier<Set<int>?>(null);
  String? _knownPassword;
  bool _usedKnownPassword = false;
  bool _saving = false;

  bool searchOpen = false;
  final searchController = TextEditingController();
  final searchFocus = FocusNode();
  bool sidebarOpen = true;
  int page = 1;
  int pageCount = 0;
  late final int initialPage;

  String get name => p.basename(widget.path);

  @override
  void initState() {
    super.initState();
    initialPage = store.lastPage(widget.path) ?? 1;
    page = initialPage;
    docRef = _makeRef();
    store.addListener(_changed);
    edit.addListener(_editChanged);
  }

  (bool, bool, bool)? _lastEditState;
  void _editChanged() {
    // Rebuild only when something the screen shows changes (painting is handled by the overlay).
    final st = (edit.active, edit.active && edit.tool.usesDrag, edit.dirty);
    if (st != _lastEditState) {
      _lastEditState = st;
      if (mounted) setState(() {});
    }
  }

  @override
  void dispose() {
    store.removeListener(_changed);
    edit.removeListener(_editChanged);
    edit.dispose();
    pageSelection.dispose();
    searcher?.removeListener(_changed);
    searcher?.dispose();
    searchController.dispose();
    searchFocus.dispose();
    super.dispose();
  }

  PdfDocumentRef _makeRef() => DocSource.ref(widget.path, version: _version, passwordProvider: _askPassword);

  /// Re-opens the file after it was changed on disk (e.g. after organizing pages).
  void reload() {
    searcher?.removeListener(_changed);
    searcher?.dispose();
    searcher = null;
    _usedKnownPassword = false;
    setState(() {
      _version++;
      docRef = _makeRef();
    });
  }

  Future<void> organizePages() async {
    if (edit.dirty) {
      AppController.instance.showMessage('Save or undo your edits first.');
      return;
    }
    final bytes = await OrganizeScreen.open(context, [widget.path]);
    if (bytes == null || !mounted) return;
    setState(() => _saving = true);
    try {
      await _overwrite(bytes);
      AppController.instance.showMessage('Saved.');
    } catch (e) {
      AppController.instance.showMessage('Could not replace the original file. Try "Save as copy". ($e)');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<String?> _askPassword() async {
    final c = TextEditingController();
    if (_knownPassword != null && !_usedKnownPassword) {
      _usedKnownPassword = true;
      return _knownPassword;
    }
    final result = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Password required'),
        content: TextField(
          controller: c,
          autofocus: true,
          obscureText: true,
          decoration: const InputDecoration(labelText: 'Password'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Open')),
        ],
      ),
    );
    if (result != null) _knownPassword = result;
    return result;
  }

  // ------------------------------------------------------------------ actions

  void openSearch() {
    setState(() => searchOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) => searchFocus.requestFocus());
  }

  void closeSearch() {
    searcher?.resetTextSearch();
    setState(() => searchOpen = false);
    if (controller.isReady) controller.requestFocus();
  }

  String _lastSearch = '';

  void _runSearch(String text) {
    final s = searcher;
    if (s == null) return;
    final q = text.trim();
    _lastSearch = q;
    if (q.isEmpty) {
      s.resetTextSearch();
      return;
    }
    Pattern pattern = q;
    // Bangla typed in Unicode also finds the same words written in Bijoy (SutonnyMJ) PDFs.
    if (RegExp(r'[ঀ-৿]').hasMatch(q)) {
      final b = unicodeToBijoy(q);
      if (b != q) pattern = RegExp('${RegExp.escape(q)}|${RegExp.escape(b)}', caseSensitive: false);
    }
    s.startTextSearch(pattern, caseInsensitive: true, goToFirstMatch: true);
  }

  Future<void> goToPageDialog() async {
    if (pageCount == 0) return;
    final c = TextEditingController(text: '$page');
    final result = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Go to page'),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(helperText: 'Enter a number from 1 to $pageCount'),
          onSubmitted: (v) => Navigator.pop(ctx, int.tryParse(v)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, int.tryParse(c.text)), child: const Text('Go')),
        ],
      ),
    );
    if (result != null) goToPage(result);
  }

  void goToPage(int n) {
    if (!controller.isReady) return;
    controller.goToPage(pageNumber: n.clamp(1, controller.pageCount), anchor: PdfPageAnchor.top);
  }

  Future<void> printDoc() async {
    if (!controller.isReady) return;
    try {
      await showPrintDialog(context, document: controller.document, name: name, currentPage: page);
    } catch (_) {
      AppController.instance.showMessage('Could not print this file.');
    }
  }

  Future<void> share() async {
    try {
      final file = isWeb ? XFile.fromData(await DocSource.read(widget.path), name: name) : XFile(widget.path);
      await SharePlus.instance.share(ShareParams(files: [file], subject: name));
    } catch (_) {
      AppController.instance.showMessage('Could not share this file.');
    }
  }

  Future<void> showInFolder() async {
    showInExplorer(widget.path);
  }

  /// Ctrl+S: there are no edits yet (editing comes in the next update), so this saves a copy.
  Future<void> saveCopy() async {
    try {
      final target = await FilePicker.saveFile(
        dialogTitle: 'Save a copy',
        fileName: '${p.basenameWithoutExtension(widget.path)} (copy).pdf',
        mimeType: 'application/pdf',
        bytes: await DocSource.read(widget.path),
      );
      if (target == null) return;
      AppController.instance.showMessage('Copy saved.');
    } catch (_) {
      AppController.instance.showMessage('Could not save a copy.');
    }
  }

  Future<void> copySelectedText() async {
    try {
      final text = await controller.textSelectionDelegate.getSelectedText();
      if (text.isEmpty) {
        AppController.instance.showMessage('Select some text first (long-press or drag over the text).');
        return;
      }
      await Clipboard.setData(ClipboardData(text: text));
      AppController.instance.showMessage('Text copied.');
    } catch (_) {
      AppController.instance.showMessage('Could not copy the text.');
    }
  }

  /// Copies the selection converted from Bijoy (SutonnyMJ) to Unicode.
  Future<void> copySelectedAsUnicode() async {
    try {
      final text = await controller.textSelectionDelegate.getSelectedText();
      if (text.isEmpty) {
        AppController.instance.showMessage('Select some text first (long-press or drag over the text).');
        return;
      }
      await Clipboard.setData(ClipboardData(text: bijoyToUnicode(text)));
      AppController.instance.showMessage('Text copied as Unicode.');
    } catch (_) {
      AppController.instance.showMessage('Could not copy the text.');
    }
  }

  /// Shows the current page's text converted from Bijoy to Unicode.
  Future<void> showBijoyPageText() async {
    if (!controller.isReady) return;
    try {
      final pdfPage = controller.document.pages[page - 1];
      final text = await pdfPage.loadStructuredText(ensureLoaded: true);
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (c) => SizedBox(
          height: MediaQuery.of(c).size.height * 0.8,
          child: BijoyPageTextSheet(pageNumber: page, rawText: text.fullText),
        ),
      );
    } catch (_) {
      AppController.instance.showMessage('Could not read the text of this page.');
    }
  }

  void zoomIn() {
    if (controller.isReady) controller.zoomUp();
  }

  void zoomOut() {
    if (controller.isReady) controller.zoomDown();
  }

  void showInfo() {
    final size = DocSource.length(widget.path);
    final mb = (size / (1024 * 1024)).toStringAsFixed(2);
    showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('File info'),
        content: SelectableText('Name: $name\nPages: $pageCount\nSize: $mb MB\nLocation: ${p.dirname(widget.path)}'),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
      ),
    );
  }

  // ------------------------------------------------------------------ editing

  void startEditing() {
    if (!controller.isReady) return;
    if (searchOpen) closeSearch();
    edit.setActive(true);
  }

  Future<void> finishEditing() async {
    if (edit.dirty) {
      final r = await _askSaveChanges();
      if (r == null) return;
      if (r) {
        final ok = await saveEdits(asCopy: false);
        if (!ok) return;
      } else {
        edit.clear();
      }
    }
    edit.setActive(false);
  }

  /// null = cancel, true = save, false = discard.
  Future<bool?> _askSaveChanges() {
    return showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Save your changes?'),
        content: Text('You have unsaved edits in "$name".'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Discard')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Save')),
        ],
      ),
    );
  }

  /// Called before closing this document. Returns false to keep it open.
  Future<bool> confirmClose() async {
    if (!edit.dirty) return true;
    final r = await _askSaveChanges();
    if (r == null) return false;
    if (r) return saveEdits(asCopy: false);
    edit.clear();
    return true;
  }

  PdfPage? _pdfPage(int n) {
    if (!controller.isReady) return null;
    final pages = controller.document.pages;
    if (n < 1 || n > pages.length) return null;
    return pages[n - 1];
  }

  /// Highlight / underline / strike out the selected text.
  Future<void> markSelection(AnnotType type) async {
    if (!controller.isReady) return;
    List<PdfPageTextRange> ranges;
    try {
      ranges = await controller.textSelectionDelegate.getSelectedTextRanges();
    } catch (_) {
      ranges = const [];
    }
    if (ranges.isEmpty) {
      AppController.instance.showMessage(
        isDesktop
            ? 'First select text with the mouse, then press this button.'
            : 'First long-press and select text, then press this button.',
      );
      return;
    }
    final out = <Annot>[];
    for (final r in ranges) {
      final pg = _pdfPage(r.pageNumber);
      if (pg == null) continue;
      final rects = <Rect>[
        for (final f in r.enumerateFragmentBoundingRects()) f.bounds.toRect(page: pg, scaledPageSize: const Size(1, 1)),
      ];
      final merged = _mergeLines(rects);
      if (merged.isEmpty) continue;
      out.add(Annot(
        type: type,
        page: r.pageNumber,
        color: type == AnnotType.highlight ? edit.markColor : edit.lineColor,
        rects: merged,
      ));
    }
    edit.add(out);
    await controller.textSelectionDelegate.clearTextSelection();
  }

  static List<Rect> _mergeLines(List<Rect> rects) {
    final list = rects.where((r) => r.width > 0 && r.height > 0).toList()
      ..sort((a, b) => a.top != b.top ? a.top.compareTo(b.top) : a.left.compareTo(b.left));
    final out = <Rect>[];
    for (final r in list) {
      if (out.isNotEmpty) {
        final last = out.last;
        final overlap = (r.bottom < last.bottom ? r.bottom : last.bottom) - (r.top > last.top ? r.top : last.top);
        final minH = r.height < last.height ? r.height : last.height;
        if (overlap > minH * 0.5) {
          out[out.length - 1] = last.expandToInclude(r);
          continue;
        }
      }
      out.add(r);
    }
    return out;
  }

  Future<void> addNote(PdfPage pg, Offset at) async {
    final c = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add note'),
        content: TextField(
          controller: c,
          autofocus: true,
          maxLines: 5,
          minLines: 2,
          decoration: const InputDecoration(hintText: 'Write your note (English or Bangla)', border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Add')),
        ],
      ),
    );
    if (text == null || text.trim().isEmpty) return;
    final (png, sizePt) = await renderTextPng(
      text: text.trim(),
      fontSizePt: 9,
      color: Colors.black,
      font: ReplaceFont.sans,
      background: const Color(0xFFFFF59D),
      maxWidthPt: 170,
      paddingPt: 5,
    );
    final img = await decodePng(png);
    final w = sizePt.width / pg.width, h = sizePt.height / pg.height;
    final left = at.dx.clamp(0.0, (1 - w).clamp(0.0, 1.0));
    final top = at.dy.clamp(0.0, (1 - h).clamp(0.0, 1.0));
    edit.add([
      Annot(
        type: AnnotType.note,
        page: pg.pageNumber,
        box: Rect.fromLTWH(left, top, w, h),
        text: text.trim(),
        png: png,
        image: img,
      ),
    ]);
  }

  Future<void> pickSignatureTool() async {
    final png = await pickSignature(context);
    if (png == null) return;
    edit.signaturePng = png;
    edit.signatureImage = await decodePng(png);
    edit.setTool(EditTool.signature);
    AppController.instance.showMessage('Tap on the page where the signature should go. Use "Select" to move or resize it.');
  }

  void placeSignature(PdfPage pg, Offset at) {
    final png = edit.signaturePng, img = edit.signatureImage;
    if (png == null || img == null) return;
    const w = 0.28;
    final h = w * (img.height / img.width) * (pg.width / pg.height);
    final a = Annot(
      type: AnnotType.image,
      page: pg.pageNumber,
      box: Rect.fromLTWH((at.dx - w / 2).clamp(0.0, 1 - w), (at.dy - h / 2).clamp(0.0, (1 - h).clamp(0.0, 1.0)), w, h),
      png: png,
      image: img,
    );
    edit.add([a]);
    edit.setTool(EditTool.select);
    edit.select(a);
  }

  /// "Edit text" tool: find the word under the tap and offer an "Edit" button beside it.
  Future<void> selectWordAt(PdfPage pg, Offset at) async {
    try {
      final t = await pg.loadStructuredText(ensureLoaded: true);
      final n = t.fullText.length < t.charRects.length ? t.fullText.length : t.charRects.length;
      Rect norm(int i) => t.charRects[i].toRect(page: pg, scaledPageSize: const Size(1, 1));
      bool isSpace(int i) => t.fullText[i].trim().isEmpty;
      // The character under the finger, or the nearest one on the same line.
      var hit = -1;
      var best = double.infinity;
      for (var i = 0; i < n; i++) {
        if (isSpace(i)) continue;
        final r = norm(i);
        if (r.inflate(0.002).contains(at)) {
          hit = i;
          break;
        }
        if (at.dy >= r.top - 0.004 && at.dy <= r.bottom + 0.004) {
          final dx = at.dx < r.left ? r.left - at.dx : (at.dx > r.right ? at.dx - r.right : 0.0);
          if (dx < best && dx < 0.03) {
            best = dx;
            hit = i;
          }
        }
      }
      if (hit < 0) {
        edit.clearWord();
        AppController.instance.showMessage('No text here. Tap on a word, or drag a box over the text.');
        return;
      }
      var s = hit, e = hit;
      final line = norm(hit);
      bool sameLine(int i) {
        final r = norm(i);
        return (r.center.dy - line.center.dy).abs() < line.height * 0.6;
      }

      while (s > 0 && !isSpace(s - 1) && sameLine(s - 1)) {
        s--;
      }
      while (e < n - 1 && !isSpace(e + 1) && sameLine(e + 1)) {
        e++;
      }
      var box = norm(s);
      for (var i = s + 1; i <= e; i++) {
        box = box.expandToInclude(norm(i));
      }
      edit.selectWord(pg.pageNumber, box.inflate(0.001));
    } catch (_) {
      AppController.instance.showMessage('Could not read the text on this page.');
    }
  }

  /// "Edit text": cover old text with white and put new text on top.
  Future<void> replaceText(PdfPage pg, Rect box) async {
    var oldText = '';
    var sizePt = box.height * pg.height * 0.8;
    try {
      final t = await pg.loadStructuredText(ensureLoaded: true);
      final buf = StringBuffer();
      final heights = <double>[];
      for (var i = 0; i < t.fullText.length && i < t.charRects.length; i++) {
        final r = t.charRects[i].toRect(page: pg, scaledPageSize: const Size(1, 1));
        if (box.contains(r.center)) {
          buf.write(t.fullText[i]);
          if (r.height > 0) heights.add(r.height * pg.height);
        }
      }
      oldText = buf.toString().trim();
      if (looksLikeBijoy(oldText)) oldText = bijoyToUnicode(oldText);
      if (heights.isNotEmpty) {
        heights.sort();
        // PDFium's character boxes span the font's full ascent..descent (about 0.92 x font size).
        sizePt = heights[heights.length ~/ 2] / 0.92;
      }
    } catch (_) {}
    if (!mounted) return;
    final result = await showDialog<ReplaceResult>(
      context: context,
      builder: (c) => ReplaceTextDialog(initialText: oldText, initialSize: sizePt.clamp(4.0, 72.0)),
    );
    if (result == null || result.text.isEmpty) return;
    final (png, sz) = await renderTextPng(
      text: result.text,
      fontSizePt: result.size,
      color: result.color,
      font: result.font,
      bold: result.bold,
      italic: result.italic,
      maxWidthPt: 3000,
    );
    final img = await decodePng(png);
    final w = sz.width / pg.width, h = sz.height / pg.height;
    final top = box.center.dy - h / 2;
    edit.add([
      Annot(type: AnnotType.image, page: pg.pageNumber, box: box.inflate(0.002), whiteout: true),
      Annot(type: AnnotType.image, page: pg.pageNumber, box: Rect.fromLTWH(box.left, top, w, h), png: png, image: img),
    ]);
  }

  /// Writes the edits into the PDF. Returns true when saved.
  Future<bool> saveEdits({required bool asCopy}) async {
    if (_saving) return false;
    if (!edit.dirty) {
      if (asCopy) await saveCopy();
      return true;
    }
    if (isWeb) {
      AppController.instance.showMessage('Saving edits works in the Android and Windows app, not in the browser preview.');
      return false;
    }
    setState(() => _saving = true);
    try {
      final bytes = await writeAnnotations(widget.path, edit.annots.toList(), passwordProvider: () => _knownPassword);
      if (asCopy) {
        final uri = await FilePicker.saveFile(
          dialogTitle: 'Save as copy',
          fileName: '${p.basenameWithoutExtension(widget.path)} (edited).pdf',
          mimeType: 'application/pdf',
          bytes: bytes,
        );
        if (uri == null) return false;
        edit.clear();
        AppController.instance.showMessage('Copy saved. The original file was not changed.');
        if (uri.scheme == 'file') {
          final path = uri.toFilePath();
          if (!isWeb && DocSource.exists(path)) unawaited(AppController.instance.open(path));
        }
        return true;
      }
      await _overwrite(bytes);
      edit.clear();
      AppController.instance.showMessage('Saved.');
      return true;
    } catch (e) {
      AppController.instance.showMessage('Saving failed. Try "Save copy". ($e)');
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Replaces the original file. The viewer first switches to the new content in memory so the
  /// file is not in use while it is being written.
  Future<void> _overwrite(Uint8List bytes) async {
    final file = File(widget.path);
    searcher?.removeListener(_changed);
    searcher?.dispose();
    searcher = null;
    setState(() {
      _version++;
      docRef = PdfDocumentRefData(bytes, sourceName: '${widget.path}#$_version');
    });
    await Future<void>.delayed(const Duration(milliseconds: 700));
    final tmp = File('${widget.path}.saving');
    try {
      await tmp.writeAsBytes(bytes, flush: true);
      try {
        await tmp.rename(widget.path);
      } on FileSystemException {
        await file.writeAsBytes(bytes, flush: true);
        if (tmp.existsSync()) await tmp.delete();
      }
    } on FileSystemException {
      if (tmp.existsSync()) await tmp.delete();
      rethrow;
    }
    reload();
  }

  // ------------------------------------------------------------------ viewer

  PdfPageLayoutStrategy get _layout {
    final single = store.readingMode == ReadingMode.singlePage;
    final cols = isDesktop ? store.columns : 1;
    if (cols == 1) {
      return SequentialPagesLayout(fitMode: single ? PdfFitMode.fit : PdfFitMode.none);
    }
    return GridPagesLayout(columns: cols, fit: single);
  }

  Widget _viewer() {
    final night = store.nightMode;
    final single = store.readingMode == ReadingMode.singlePage;
    Widget viewer = PdfViewer(
      docRef,
      key: ValueKey(_version),
      controller: controller,
      initialPageNumber: initialPage,
      params: PdfViewerParams(
        layoutStrategy: _layout,
        paging: single ? const PdfPaging() : null,
        backgroundColor: night ? const Color(0xFFBDBDBD) : const Color(0xFFE0E0E0),
        textSelectionParams: PdfTextSelectionParams(),
        // PC right-click menu: add "Save this page".
        customizeContextMenuItems: isDesktop
            ? (params, items) {
                items.add(ContextMenuButtonItem(
                  label: 'Save this page',
                  onPressed: () {
                    params.dismissContextMenu();
                    saveThisPage();
                  },
                ));
                items.add(ContextMenuButtonItem(
                  label: 'Select pages to save',
                  onPressed: () {
                    params.dismissContextMenu();
                    selectPagesToSave();
                  },
                ));
              }
            : null,
        panEnabled: !(edit.active && edit.tool.usesDrag),
        pageOverlaysBuilder: (context, pageRect, pdfPage) => [
          EditPageOverlay(
            edit: edit,
            page: pdfPage,
            onNote: addNote,
            onTextBox: replaceText,
            onSignature: placeSignature,
            onWordTap: selectWordAt,
          ),
        ],
        keyHandlerParams: const PdfViewerKeyHandlerParams(autofocus: true),
        sizeDelegateProvider: PdfViewerSizeDelegateProviderLegacy(maxScale: 10),
        pagePaintCallbacks: [if (searcher != null) searcher!.pageTextMatchPaintCallback],
        linkHandlerParams: PdfLinkHandlerParams(
          onLinkTap: (link) {
            // Offline app: only links inside the document are followed.
            if (link.dest != null) controller.goToDest(link.dest);
          },
        ),
        onViewerReady: (document, c) {
          searcher?.removeListener(_changed);
          searcher = PdfTextSearcher(c)..addListener(_changed);
          setState(() {
            pageCount = document.pages.length;
            page = c.pageNumber ?? page;
          });
        },
        onPageChanged: (n) {
          if (n == null) return;
          store.setLastPage(widget.path, n);
          if (mounted && n != page) setState(() => page = n);
        },
        viewerOverlayBuilder: (context, size, handleLinkTap) => [
          PdfViewerScrollThumb(
            controller: controller,
            orientation: ScrollbarOrientation.right,
            thumbSize: const Size(44, 26),
            thumbBuilder: (context, thumbSize, pageNumber, controller) => Container(
              decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(4)),
              child: Center(
                child: Text('${pageNumber ?? ''}', style: const TextStyle(color: Colors.white, fontSize: 12)),
              ),
            ),
          ),
        ],
      ),
    );
    if (night) {
      viewer = ColorFiltered(colorFilter: const ColorFilter.matrix(_invertMatrix), child: viewer);
    }
    return viewer;
  }

  Widget _viewerWithBusy() {
    return Stack(
      children: [
        Positioned.fill(child: _viewer()),
        if (_saving)
          const Positioned.fill(
            child: ColoredBox(
              color: Color(0x66000000),
              child: Center(
                child: Card(
                  child: Padding(
                    padding: EdgeInsets.all(20),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [CircularProgressIndicator(), SizedBox(width: 16), Text('Saving…')],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _editToolbar({bool compact = false}) {
    return EditToolbar(
      edit: edit,
      compact: compact,
      onMark: markSelection,
      onPickSignature: pickSignatureTool,
      onSave: () => saveEdits(asCopy: false),
      onSaveCopy: () => saveEdits(asCopy: true),
      onDone: finishEditing,
    );
  }

  /// Page thumbnails. In "select" mode ([pageSelection] not null) a tap ticks pages instead of jumping.
  Widget _thumbnails({required bool grid, VoidCallback? onPicked, VoidCallback? onBeforeSave}) {
    return ValueListenableBuilder<Set<int>?>(
      valueListenable: pageSelection,
      builder: (context, selection, _) {
        final scheme = Theme.of(context).colorScheme;
        final selecting = selection != null;
        final header = Padding(
          padding: const EdgeInsets.fromLTRB(10, 2, 2, 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      selecting
                          ? (selection.isEmpty ? 'Tap pages to select' : '${selection.length} selected')
                          : 'Pages',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (!selecting)
                    TextButton.icon(
                      onPressed: () => pageSelection.value = <int>{},
                      icon: const Icon(Icons.checklist_rounded, size: 18),
                      label: const Text('Select'),
                    )
                  else
                    IconButton(
                      tooltip: 'Cancel',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.close, size: 20),
                      onPressed: () => pageSelection.value = null,
                    ),
                ],
              ),
              if (selecting)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4, right: 6),
                  child: Row(
                    children: [
                      TextButton(
                        style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                        onPressed: () => pageSelection.value = {for (var i = 1; i <= pageCount; i++) i},
                        child: const Text('All'),
                      ),
                      const Spacer(),
                      FilledButton.icon(
                        style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
                        icon: const Icon(Icons.file_download_outlined, size: 18),
                        label: const Text('Save'),
                        onPressed: selection.isEmpty
                            ? null
                            : () {
                                final pages = selection.toList()..sort();
                                pageSelection.value = null;
                                onBeforeSave?.call();
                                saveSelectedPages(pages);
                              },
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );

        final body = PdfDocumentViewBuilder(
          documentRef: docRef,
          builder: (context, document) {
            if (document == null) return const Center(child: CircularProgressIndicator());
            // Each tile listens to the selection itself (the page list does not rebuild its tiles).
            Widget item(int index) => ValueListenableBuilder<Set<int>?>(
              valueListenable: pageSelection,
              builder: (context, selection, _) => _thumbTile(document, index, selection, onPicked),
            );
            return _thumbList(document, grid, item);
          },
        );
        return Column(children: [header, const Divider(height: 1), Expanded(child: body)]);
      },
    );
  }

  Widget _thumbList(PdfDocument document, bool grid, Widget Function(int) item) {
    if (grid) {
      return GridView.builder(
        padding: const EdgeInsets.all(8),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 140, childAspectRatio: 0.7),
        itemCount: document.pages.length,
        itemBuilder: (c, i) => item(i),
      );
    }
    return ListView.builder(
      itemExtent: 200,
      itemCount: document.pages.length,
      itemBuilder: (c, i) => item(i),
    );
  }

  Widget _thumbTile(PdfDocument document, int index, Set<int>? selection, VoidCallback? onPicked) {
              final scheme = Theme.of(context).colorScheme;
              final selecting = selection != null;
              final n = index + 1;
              final current = n == page;
              final ticked = selection?.contains(n) ?? false;
              return InkWell(
                onTap: () {
                  if (selecting) {
                    final next = {...selection};
                    if (!next.remove(n)) next.add(n);
                    pageSelection.value = next;
                    return;
                  }
                  goToPage(n);
                  onPicked?.call();
                },
                onLongPress: selecting ? null : () => pageSelection.value = {n},
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Column(
                    children: [
                      Expanded(
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: Container(
                                decoration: BoxDecoration(
                                  border: Border.all(
                                    color: ticked || (!selecting && current) ? scheme.primary : Colors.black12,
                                    width: ticked || (!selecting && current) ? 3 : 1,
                                  ),
                                ),
                                child: PdfPageView(document: document, pageNumber: n, maximumDpi: 72),
                              ),
                            ),
                            if (selecting)
                              Positioned(
                                right: 4,
                                top: 4,
                                child: Icon(
                                  ticked ? Icons.check_circle : Icons.radio_button_unchecked,
                                  color: ticked ? scheme.primary : Colors.black45,
                                  size: 22,
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text('$n', style: TextStyle(fontWeight: current ? FontWeight.bold : FontWeight.normal)),
                    ],
                  ),
                ),
              );
  }

  void _showThumbnailSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => ValueListenableBuilder<Set<int>?>(
        valueListenable: pageSelection,
        // Phone Back button: first leave "select" mode, then close the sheet.
        builder: (c2, selection, child) => PopScope(
          canPop: selection == null,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) pageSelection.value = null;
          },
          child: child!,
        ),
        child: SizedBox(
          height: MediaQuery.of(c).size.height * 0.7,
          child: _thumbnails(
            grid: true,
            onPicked: () => Navigator.pop(c),
            onBeforeSave: () => Navigator.pop(c),
          ),
        ),
      ),
    ).whenComplete(() => pageSelection.value = null);
  }

  /// Phone menu: open the page list ready to tick pages.
  void selectPagesToSave() {
    if (isDesktop) {
      setState(() => sidebarOpen = true);
      pageSelection.value = <int>{};
      return;
    }
    _showThumbnailSheet();
    pageSelection.value = <int>{};
  }

  // ------------------------------------------------------------------ save pages

  /// Asks how to save. Returns true for PDF, false for images, null if cancelled.
  Future<bool?> _askPdfOrImage({required String title, required String pdfLabel, required String imageLabel}) {
    return showDialog<bool>(
      context: context,
      builder: (c) => SimpleDialog(
        title: Text(title),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(c, true),
            child: ListTile(
              leading: const Icon(Icons.picture_as_pdf_outlined, color: Color(0xFFD93025)),
              title: Text(pdfLabel),
              subtitle: const Text('Keeps the text sharp and selectable'),
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(c, false),
            child: ListTile(
              leading: const Icon(Icons.image_outlined, color: Color(0xFF00897B)),
              title: Text(imageLabel),
              subtitle: const Text('High-quality JPG picture'),
            ),
          ),
          if (edit.dirty)
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 4, 24, 0),
              child: Text('Unsaved edits are not included. Save your edits first to include them.', style: TextStyle(fontSize: 12)),
            ),
        ],
      ),
    );
  }

  /// "Save this page": saves the page on screen to Downloads.
  Future<void> saveThisPage() async {
    if (!controller.isReady || pageCount == 0) return;
    final n = page;
    final asPdf = await _askPdfOrImage(title: 'Save page $n', pdfLabel: 'Save as PDF', imageLabel: 'Save as Image (JPG)');
    if (asPdf == null) return;
    await _savePages([n], asPdf: asPdf);
  }

  Future<void> saveSelectedPages(List<int> pages) async {
    if (pages.isEmpty) return;
    if (pages.length == 1) {
      final asPdf = await _askPdfOrImage(title: 'Save page ${pages.first}', pdfLabel: 'Save as PDF', imageLabel: 'Save as Image (JPG)');
      if (asPdf != null) await _savePages(pages, asPdf: asPdf);
      return;
    }
    final asPdf = await _askPdfOrImage(
      title: 'Save ${pages.length} pages',
      pdfLabel: 'One PDF file',
      imageLabel: 'Separate images (JPG)',
    );
    if (asPdf == null) return;
    await _savePages(pages, asPdf: asPdf);
  }

  static String _rangeLabel(List<int> pages) {
    if (pages.length == 1) return 'page ${pages.first}';
    final contiguous = pages.last - pages.first + 1 == pages.length;
    return contiguous ? 'pages ${pages.first}-${pages.last}' : '${pages.length} pages';
  }

  Future<void> _savePages(List<int> pages, {required bool asPdf}) async {
    if (!controller.isReady || _saving) return;
    final base = p.basenameWithoutExtension(name);
    setState(() => _saving = true);
    try {
      final doc = controller.document;
      final saved = <SavedFile>[];
      if (asPdf) {
        final bytes = await pagesToPdf(doc, pages);
        saved.add(await Downloads.save('$base - ${_rangeLabel(pages)}.pdf', 'application/pdf', bytes));
      } else {
        for (final n in pages) {
          final bytes = await pageToJpg(doc.pages[n - 1]);
          saved.add(await Downloads.save('$base - page $n.jpg', 'image/jpeg', bytes));
        }
      }
      AppController.instance.showSavedFiles(saved);
    } catch (e) {
      AppController.instance.showMessage(
        e is PlatformException && e.code == 'permission'
            ? 'Please allow storage access, then try again.'
            : 'Could not save. Please try again.',
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _searchBar() {
    final s = searcher;
    String status = '';
    if (s != null && searchController.text.trim().isNotEmpty) {
      if (s.isSearching && s.matches.isEmpty) {
        status = 'Searching…';
      } else if (s.matches.isEmpty) {
        status = s.isSearchComplete ? 'No results' : '';
      } else {
        status = '${(s.currentIndex ?? 0) + 1} / ${s.matches.length}${s.isSearchComplete ? '' : '+'}';
      }
    }
    return Material(
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: searchController,
                focusNode: searchFocus,
                textInputAction: TextInputAction.search,
                decoration: const InputDecoration(
                  hintText: 'Search in document',
                  prefixIcon: Icon(Icons.search),
                  isDense: true,
                  border: InputBorder.none,
                ),
                onSubmitted: (v) {
                  if (s != null && s.hasMatches && _lastSearch == v.trim()) {
                    s.goToNextMatch();
                  } else {
                    _runSearch(v);
                  }
                  searchFocus.requestFocus();
                },
              ),
            ),
            Text(status, style: Theme.of(context).textTheme.bodySmall),
            IconButton(
              tooltip: 'Previous',
              icon: const Icon(Icons.keyboard_arrow_up),
              onPressed: s != null && s.hasMatches ? () => s.goToPrevMatch() : null,
            ),
            IconButton(
              tooltip: 'Next',
              icon: const Icon(Icons.keyboard_arrow_down),
              onPressed: s != null && s.hasMatches ? () => s.goToNextMatch() : null,
            ),
            IconButton(tooltip: 'Close search', icon: const Icon(Icons.close), onPressed: closeSearch),
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------------------ layout

  @override
  Widget build(BuildContext context) {
    return isDesktop ? _buildDesktop(context) : _buildMobile(context);
  }

  Widget _buildMobile(BuildContext context) {
    final fav = store.isFavorite(widget.path);
    return PopScope(
      canPop: !searchOpen && !edit.active && !edit.dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (searchOpen) {
          closeSearch();
        } else if (edit.active && !edit.dirty) {
          edit.setActive(false);
        } else if (await confirmClose() && context.mounted) {
          edit.setActive(false);
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16)),
          actions: [
            PopupMenuButton<String>(
              tooltip: 'More',
              onSelected: (v) {
                switch (v) {
                  case 'continuous':
                    store.setReadingMode(ReadingMode.continuous);
                  case 'single':
                    store.setReadingMode(ReadingMode.singlePage);
                  case 'copy':
                    copySelectedText();
                  case 'copyuni':
                    copySelectedAsUnicode();
                  case 'bijoy':
                    showBijoyPageText();
                  case 'share':
                    share();
                  case 'savepage':
                    saveThisPage();
                  case 'savepages':
                    selectPagesToSave();
                  case 'print':
                    printDoc();
                  case 'star':
                    store.toggleFavorite(widget.path);
                  case 'organize':
                    organizePages();
                  case 'info':
                    showInfo();
                }
              },
              itemBuilder: (c) => [
                CheckedPopupMenuItem(
                  value: 'continuous',
                  checked: store.readingMode == ReadingMode.continuous,
                  child: const Text('Continuous scroll'),
                ),
                CheckedPopupMenuItem(
                  value: 'single',
                  checked: store.readingMode == ReadingMode.singlePage,
                  child: const Text('One page at a time'),
                ),
                const PopupMenuDivider(),
                const PopupMenuItem(value: 'copy', child: Text('Copy selected text')),
                const PopupMenuItem(value: 'copyuni', child: Text('Copy selected as Unicode (Bijoy fix)')),
                const PopupMenuItem(value: 'bijoy', child: Text('Fix Bijoy text on this page')),
                const PopupMenuItem(value: 'share', child: Text('Share')),
                const PopupMenuItem(value: 'savepage', child: Text('Save this page')),
                const PopupMenuItem(value: 'savepages', child: Text('Select pages to save')),
                const PopupMenuItem(value: 'print', child: Text('Print')),
                PopupMenuItem(value: 'star', child: Text(fav ? 'Remove star' : 'Star this file')),
                const PopupMenuItem(value: 'organize', child: Text('Organize pages')),
                const PopupMenuItem(value: 'info', child: Text('File info')),
              ],
            ),
          ],
        ),
        body: Column(
          children: [
            if (searchOpen) _searchBar(),
            Expanded(child: _viewerWithBusy()),
          ],
        ),
        bottomNavigationBar: edit.active
            ? SafeArea(child: _editToolbar(compact: true))
            : _MobileBottomBar(
                children: [
                  _BarAction(icon: Icons.grid_view_rounded, label: 'Pages', onTap: _showThumbnailSheet),
                  _BarAction(
                    icon: Icons.tag_rounded,
                    label: pageCount == 0 ? 'Page' : '$page / $pageCount',
                    onTap: goToPageDialog,
                  ),
                  _BarAction(icon: Icons.search_rounded, label: 'Search', onTap: openSearch),
                  _BarAction(icon: Icons.edit_outlined, label: 'Edit', onTap: startEditing),
                  _BarAction(
                    icon: store.nightMode ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
                    label: store.nightMode ? 'Day' : 'Night',
                    onTap: () => store.setNightMode(!store.nightMode),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildDesktop(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fav = store.isFavorite(widget.path);
    return Column(
      children: [
        Material(
          color: scheme.surfaceContainer,
          child: SizedBox(
            height: 48,
            child: Row(
              children: [
                const SizedBox(width: 4),
                IconButton(
                  tooltip: 'Page thumbnails',
                  isSelected: sidebarOpen,
                  icon: const Icon(Icons.view_sidebar_outlined),
                  onPressed: () => setState(() => sidebarOpen = !sidebarOpen),
                ),
                const VerticalDivider(indent: 10, endIndent: 10),
                IconButton(
                  tooltip: 'Previous page',
                  icon: const Icon(Icons.keyboard_arrow_up),
                  onPressed: () => goToPage(page - 1),
                ),
                TextButton(
                  onPressed: goToPageDialog,
                  child: Text(pageCount == 0 ? '…' : 'Page $page / $pageCount'),
                ),
                IconButton(
                  tooltip: 'Next page',
                  icon: const Icon(Icons.keyboard_arrow_down),
                  onPressed: () => goToPage(page + 1),
                ),
                const VerticalDivider(indent: 10, endIndent: 10),
                IconButton(tooltip: 'Zoom out (Ctrl + scroll)', icon: const Icon(Icons.zoom_out), onPressed: zoomOut),
                IconButton(tooltip: 'Zoom in (Ctrl + scroll)', icon: const Icon(Icons.zoom_in), onPressed: zoomIn),
                const VerticalDivider(indent: 10, endIndent: 10),
                _viewMenu(),
                IconButton(
                  tooltip: 'Night mode',
                  isSelected: store.nightMode,
                  icon: Icon(store.nightMode ? Icons.light_mode : Icons.dark_mode),
                  onPressed: () => store.setNightMode(!store.nightMode),
                ),
                const Spacer(),
                FilledButton.tonalIcon(
                  onPressed: edit.active ? finishEditing : startEditing,
                  icon: Icon(edit.active ? Icons.check : Icons.edit),
                  label: Text(edit.active ? 'Done editing' : 'Edit'),
                ),
                const SizedBox(width: 4),
                IconButton(tooltip: 'Search (Ctrl+F)', icon: const Icon(Icons.search), onPressed: openSearch),
                IconButton(tooltip: 'Copy selected text', icon: const Icon(Icons.copy), onPressed: copySelectedText),
                IconButton(
                  tooltip: 'Save this page (PDF or JPG) to Downloads',
                  icon: const Icon(Icons.file_download_outlined),
                  onPressed: saveThisPage,
                ),
                IconButton(tooltip: 'Print (Ctrl+P)', icon: const Icon(Icons.print), onPressed: printDoc),
                IconButton(tooltip: 'Save a copy (Ctrl+S)', icon: const Icon(Icons.save_alt), onPressed: saveCopy),
                IconButton(
                  tooltip: fav ? 'Remove star' : 'Star this file',
                  icon: Icon(fav ? Icons.star : Icons.star_border, color: fav ? Colors.amber : null),
                  onPressed: () => store.toggleFavorite(widget.path),
                ),
                PopupMenuButton<String>(
                  tooltip: 'More',
                  onSelected: (v) {
                    if (v == 'folder') showInFolder();
                    if (v == 'info') showInfo();
                    if (v == 'organize') organizePages();
                    if (v == 'savepages') selectPagesToSave();
                    if (v == 'copyuni') copySelectedAsUnicode();
                    if (v == 'bijoy') showBijoyPageText();
                    if (v == 'converter') BijoyScreen.open(context);
                  },
                  itemBuilder: (c) => const [
                    PopupMenuItem(value: 'bijoy', child: Text('Fix Bijoy text on this page')),
                    PopupMenuItem(value: 'copyuni', child: Text('Copy selected as Unicode (Bijoy fix)')),
                    PopupMenuItem(value: 'converter', child: Text('Bijoy ↔ Unicode converter')),
                    PopupMenuDivider(),
                    PopupMenuItem(value: 'savepages', child: Text('Select pages to save')),
                    PopupMenuItem(value: 'organize', child: Text('Organize pages (rotate, delete, move, merge, extract)')),
                    PopupMenuItem(value: 'folder', child: Text('Show in folder')),
                    PopupMenuItem(value: 'info', child: Text('File info')),
                  ],
                ),
                const SizedBox(width: 4),
              ],
            ),
          ),
        ),
        if (searchOpen) _searchBar(),
        if (edit.active) _editToolbar(),
        Expanded(
          child: Row(
            children: [
              if (sidebarOpen)
                Container(
                  width: 170,
                  color: scheme.surfaceContainerLow,
                  child: _thumbnails(grid: false),
                ),
              if (sidebarOpen) VerticalDivider(width: 1, color: scheme.outlineVariant),
              Expanded(child: _viewerWithBusy()),
            ],
          ),
        ),
      ],
    );
  }

  Widget _viewMenu() {
    return MenuAnchor(
      menuChildren: [
        RadioMenuButton<ReadingMode>(
          value: ReadingMode.continuous,
          groupValue: store.readingMode,
          onChanged: (v) => store.setReadingMode(v!),
          child: const Text('Continuous scroll'),
        ),
        RadioMenuButton<ReadingMode>(
          value: ReadingMode.singlePage,
          groupValue: store.readingMode,
          onChanged: (v) => store.setReadingMode(v!),
          child: const Text('One page at a time'),
        ),
        const Divider(),
        for (final n in [1, 2, 3])
          RadioMenuButton<int>(
            value: n,
            groupValue: store.columns,
            onChanged: (v) => store.setColumns(v!),
            child: Text(n == 1 ? '1 page side by side' : '$n pages side by side'),
          ),
      ],
      builder: (context, menu, child) => IconButton(
        tooltip: 'View',
        icon: Icon(store.columns == 1 ? Icons.view_agenda_outlined : Icons.view_week_outlined),
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
      ),
    );
  }
}

/// Slim bottom bar for the phone reader.
class _MobileBottomBar extends StatelessWidget {
  const _MobileBottomBar({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainer,
      child: SafeArea(
        top: false,
        child: Container(
          height: 54,
          decoration: BoxDecoration(border: Border(top: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5), width: 0.5))),
          child: Row(children: [for (final c in children) Expanded(child: c)]),
        ),
      ),
    );
  }
}

class _BarAction extends StatelessWidget {
  const _BarAction({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 21, color: scheme.onSurfaceVariant),
          const SizedBox(height: 3),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w500, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
