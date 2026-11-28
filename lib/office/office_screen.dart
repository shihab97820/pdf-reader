import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:two_dimensional_scrollables/two_dimensional_scrollables.dart';

import '../app_controller.dart';
import '../services/doc_source.dart';
import '../services/doc_types.dart';
import '../services/store.dart';
import 'docx.dart';
import 'export_pdf.dart';
import 'pptx.dart';
import 'xlsx.dart';

/// Viewer for Word, Excel and PowerPoint files (view only).
class OfficeScreen extends StatefulWidget {
  const OfficeScreen({super.key, required this.path, this.autoExportPdf = false});
  final String path;

  /// Used by "Convert to PDF": show "Save as PDF" as soon as the file is loaded.
  final bool autoExportPdf;

  @override
  State<OfficeScreen> createState() => OfficeScreenState();
}

class OfficeScreenState extends State<OfficeScreen> {
  late final DocKind kind = docKindOf(widget.path);
  bool loading = true;
  String? error;
  DocxDocument? docx;
  XlsxWorkbook? xlsx;
  PptxDocument? pptx;

  double zoom = 1.0;
  bool searchOpen = false;
  final searchController = TextEditingController();
  final searchFocus = FocusNode();
  String query = '';
  int matchIndex = 0;

  // docx
  final Map<DocPara, GlobalKey> _paraKeys = {};
  List<DocPara> _docxMatches = [];

  // pptx
  final _pageController = PageController();
  int slide = 0;
  List<int> _slideMatches = [];

  // xlsx
  int sheetIndex = 0;
  (int, int)? selectedCell;
  List<(int, int)> _cellMatches = [];
  final _vScroll = ScrollController();
  final _hScroll = ScrollController();

  String get name => p.basename(widget.path);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    searchController.dispose();
    searchFocus.dispose();
    _pageController.dispose();
    _vScroll.dispose();
    _hScroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      switch (kind) {
        case DocKind.word:
          docx = await DocxParser.load(widget.path);
          for (final para in docx!.allParagraphs) {
            _paraKeys[para] = GlobalKey();
          }
        case DocKind.excel:
          xlsx = await XlsxParser.load(widget.path);
          xlsx!.sheet(0);
        case DocKind.powerpoint:
          pptx = await PptxParser.load(widget.path);
          if (pptx!.slides.isEmpty) throw const FormatException('No slides');
        default:
          throw const FormatException('Unsupported');
      }
    } catch (e) {
      error = 'Sorry, this file could not be shown. It may be damaged, password-protected, '
          'or in an older format (.doc / .xls / .ppt are not supported).';
    }
    if (mounted) setState(() => loading = false);
    if (widget.autoExportPdf && error == null && mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) saveCopy();
      });
    }
  }

  // ------------------------------------------------------------------ actions

  void zoomIn() => setState(() => zoom = math.min(zoom * 1.2, 5));
  void zoomOut() => setState(() => zoom = math.max(zoom / 1.2, 0.3));

  void openSearch() {
    setState(() => searchOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) => searchFocus.requestFocus());
  }

  void closeSearch() {
    setState(() {
      searchOpen = false;
      query = '';
      searchController.clear();
      _docxMatches = [];
      _slideMatches = [];
      _cellMatches = [];
    });
  }

  int get matchCount => switch (kind) {
    DocKind.word => _docxMatches.length,
    DocKind.powerpoint => _slideMatches.length,
    DocKind.excel => _cellMatches.length,
    _ => 0,
  };

  void _runSearch(String text) {
    final q = text.trim().toLowerCase();
    setState(() {
      query = q;
      matchIndex = 0;
      if (q.isEmpty) {
        _docxMatches = [];
        _slideMatches = [];
        _cellMatches = [];
        return;
      }
      if (docx != null) _docxMatches = docx!.allParagraphs.where((pa) => pa.plainText.toLowerCase().contains(q)).toList();
      if (pptx != null) {
        _slideMatches = [
          for (var i = 0; i < pptx!.slides.length; i++)
            if (pptx!.slides[i].plainText.toLowerCase().contains(q)) i,
        ];
      }
      if (xlsx != null) {
        final sh = xlsx!.sheet(sheetIndex);
        final rows = sh.rows.keys.toList()..sort();
        _cellMatches = [
          for (final r in rows)
            for (final c in (sh.rows[r]!.keys.toList()..sort()))
              if (sh.rows[r]![c]!.text.toLowerCase().contains(q)) (r, c),
        ];
      }
    });
    if (matchCount == 0) {
      AppController.instance.showMessage('No results');
    } else {
      _showMatch();
    }
  }

  void _step(int d) {
    if (matchCount == 0) return;
    setState(() => matchIndex = (matchIndex + d) % matchCount);
    if (matchIndex < 0) matchIndex += matchCount;
    _showMatch();
  }

  void _showMatch() {
    switch (kind) {
      case DocKind.word:
        final para = _docxMatches[matchIndex];
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final ctx = _paraKeys[para]?.currentContext;
          if (ctx != null) Scrollable.ensureVisible(ctx, alignment: 0.3, duration: const Duration(milliseconds: 250));
        });
      case DocKind.powerpoint:
        _goToSlide(_slideMatches[matchIndex]);
      case DocKind.excel:
        final (r, c) = _cellMatches[matchIndex];
        setState(() => selectedCell = (r, c));
        WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToCell(r, c));
      default:
        break;
    }
  }

  void _goToSlide(int i) {
    if (pptx == null) return;
    final n = i.clamp(0, pptx!.slides.length - 1);
    if (_pageController.hasClients) _pageController.jumpToPage(n);
    setState(() => slide = n);
  }

  Future<Uint8List?> _exportPdf() async {
    if (docx != null) {
      const size = Size(794, 1123); // A4 at 96 dpi
      final measureKey = GlobalKey();
      return exportPagesToPdf(
        context,
        pageSize: size,
        countPages: () {
          final h = measureKey.currentContext?.size?.height ?? size.height;
          return (h / size.height).ceil();
        },
        buildPage: (i) => ClipRect(
          child: OverflowBox(
            alignment: Alignment.topCenter,
            minHeight: 0,
            maxHeight: double.infinity,
            child: Transform.translate(
              offset: Offset(0, -i * size.height),
              child: KeyedSubtree(key: measureKey, child: DocxView(doc: docx!, zoom: size.width / (docxPageWidthPt * 1.333))),
            ),
          ),
        ),
      );
    }
    if (pptx != null) {
      final w = 1280.0, h = 1280.0 * pptx!.height / pptx!.width;
      return exportPagesToPdf(
        context,
        pageSize: Size(w, h),
        pageCount: pptx!.slides.length,
        buildPage: (i) => SlideView(doc: pptx!, slide: pptx!.slides[i], width: w),
      );
    }
    if (xlsx != null) {
      final sh = xlsx!.sheet(sheetIndex);
      const size = Size(1123, 794); // A4 landscape
      const rowH = 22.0, margin = 30.0;
      final rowsPerPage = ((size.height - margin * 2) / rowH).floor();
      final colChunks = <(int, int)>[];
      var start = 0;
      while (start < math.max(sh.maxCol, 1)) {
        var w = 0.0, end = start;
        while (end < math.max(sh.maxCol, 1) && (w + _colW(sh, end, 1) <= size.width - margin * 2 || end == start)) {
          w += _colW(sh, end, 1);
          end++;
        }
        colChunks.add((start, end));
        start = end;
      }
      final rowPages = math.max(1, (sh.maxRow / rowsPerPage).ceil());
      return exportPagesToPdf(
        context,
        pageSize: size,
        pageCount: rowPages * colChunks.length,
        buildPage: (i) {
          final rp = i ~/ colChunks.length, cp = i % colChunks.length;
          final (c0, c1) = colChunks[cp];
          final r0 = rp * rowsPerPage, r1 = math.min(r0 + rowsPerPage, sh.maxRow);
          return Padding(
            padding: const EdgeInsets.all(margin),
            child: Align(
              alignment: Alignment.topLeft,
              child: Table(
                border: TableBorder.all(color: const Color(0xFFBDBDBD), width: 0.5),
                defaultColumnWidth: const IntrinsicColumnWidth(),
                columnWidths: {for (var c = c0; c < c1; c++) c - c0: FixedColumnWidth(_colW(sh, c, 1))},
                children: [
                  for (var r = r0; r < r1; r++)
                    TableRow(children: [for (var c = c0; c < c1; c++) _cellWidget(sh.cell(r, c), 1, rowH)]),
                ],
              ),
            ),
          );
        },
      );
    }
    return null;
  }

  /// Save as PDF (Ctrl+S).
  Future<void> saveCopy() async {
    final bytes = await _exportPdf();
    if (bytes == null) return;
    try {
      final uri = await FilePicker.saveFile(
        dialogTitle: 'Save as PDF',
        fileName: '${p.basenameWithoutExtension(widget.path)}.pdf',
        mimeType: 'application/pdf',
        bytes: bytes,
      );
      if (uri == null) return;
      AppController.instance.showMessage('PDF saved.');
      if (!isWeb && uri.scheme == 'file' && DocSource.exists(uri.toFilePath())) {
        unawaited(AppController.instance.open(uri.toFilePath()));
      }
    } catch (_) {
      AppController.instance.showMessage('Could not save the PDF.');
    }
  }

  Future<void> printDoc() async {
    final bytes = await _exportPdf();
    if (bytes == null) return;
    try {
      await Printing.layoutPdf(name: name, onLayout: (_) async => bytes);
    } catch (_) {
      AppController.instance.showMessage('Could not print.');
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

  // ------------------------------------------------------------------ UI

  @override
  Widget build(BuildContext context) {
    final fav = Store.instance.isFavorite(widget.path);
    final toolbar = <Widget>[
      IconButton(tooltip: 'Zoom out', icon: const Icon(Icons.zoom_out), onPressed: zoomOut),
      IconButton(tooltip: 'Zoom in', icon: const Icon(Icons.zoom_in), onPressed: zoomIn),
      IconButton(tooltip: 'Search (Ctrl+F)', icon: const Icon(Icons.search), onPressed: openSearch),
      PopupMenuButton<String>(
        tooltip: 'More',
        onSelected: (v) {
          switch (v) {
            case 'pdf':
              saveCopy();
            case 'print':
              printDoc();
            case 'share':
              share();
            case 'star':
              Store.instance.toggleFavorite(widget.path);
              setState(() {});
            case 'folder':
              if (isWindows) showInExplorer(widget.path);
          }
        },
        itemBuilder: (c) => [
          const PopupMenuItem(value: 'pdf', child: Text('Save as PDF')),
          const PopupMenuItem(value: 'print', child: Text('Print')),
          if (!isDesktop) const PopupMenuItem(value: 'share', child: Text('Share')),
          if (isWindows) const PopupMenuItem(value: 'folder', child: Text('Show in folder')),
          PopupMenuItem(value: 'star', child: Text(fav ? 'Remove star' : 'Star this file')),
        ],
      ),
    ];

    final body = Column(
      children: [
        if (searchOpen) _searchBar(),
        Expanded(child: _body()),
      ],
    );

    if (isDesktop) {
      final scheme = Theme.of(context).colorScheme;
      return Column(
        children: [
          Material(
            color: scheme.surfaceContainer,
            child: SizedBox(
              height: 48,
              child: Row(
                children: [
                  const SizedBox(width: 12),
                  Icon(kind.icon, color: kind.color, size: 20),
                  const SizedBox(width: 8),
                  Expanded(child: Text('${kind.label} – view only', style: Theme.of(context).textTheme.bodySmall)),
                  ...toolbar,
                  const SizedBox(width: 4),
                ],
              ),
            ),
          ),
          Expanded(child: body),
        ],
      );
    }
    return PopScope(
      canPop: !searchOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && searchOpen) closeSearch();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16)),
          actions: toolbar,
        ),
        body: body,
      ),
    );
  }

  Widget _searchBar() {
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
                  if (v.trim().toLowerCase() == query && matchCount > 0) {
                    _step(1);
                  } else {
                    _runSearch(v);
                  }
                  searchFocus.requestFocus();
                },
              ),
            ),
            if (query.isNotEmpty) Text(matchCount == 0 ? 'No results' : '${matchIndex + 1} / $matchCount'),
            IconButton(tooltip: 'Previous', icon: const Icon(Icons.keyboard_arrow_up), onPressed: matchCount > 0 ? () => _step(-1) : null),
            IconButton(tooltip: 'Next', icon: const Icon(Icons.keyboard_arrow_down), onPressed: matchCount > 0 ? () => _step(1) : null),
            IconButton(tooltip: 'Close search', icon: const Icon(Icons.close), onPressed: closeSearch),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    if (loading) return const Center(child: CircularProgressIndicator());
    if (error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.sentiment_dissatisfied, size: 48, color: Theme.of(context).colorScheme.outline),
              const SizedBox(height: 12),
              Text(error!, textAlign: TextAlign.center),
            ],
          ),
        ),
      );
    }
    if (docx != null) return _docxBody();
    if (pptx != null) return _pptxBody();
    if (xlsx != null) return _xlsxBody();
    return const SizedBox();
  }

  // ------------------------------------------------------------------ Word

  Widget _docxBody() {
    final current = _docxMatches.isEmpty ? null : _docxMatches[matchIndex];
    return ColoredBox(
      color: const Color(0xFFE0E0E0),
      child: LayoutBuilder(
        builder: (context, cons) {
          final fitZoom = math.min(1.0, (cons.maxWidth - 16) / (docxPageWidthPt * 1.333));
          final z = fitZoom * zoom;
          return Scrollbar(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minWidth: cons.maxWidth),
                  child: Center(
                    child: SelectionArea(
                      child: Material(
                        elevation: 2,
                        child: DocxView(doc: docx!, zoom: z, query: query, paraKeys: _paraKeys, currentMatchPara: current),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  // ------------------------------------------------------------------ PowerPoint

  Widget _pptxBody() {
    final doc = pptx!;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _goToSlide(slide + 1),
        const SingleActivator(LogicalKeyboardKey.pageDown): () => _goToSlide(slide + 1),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _goToSlide(slide - 1),
        const SingleActivator(LogicalKeyboardKey.pageUp): () => _goToSlide(slide - 1),
      },
      child: Focus(
        autofocus: true,
        child: Column(
          children: [
            Expanded(
              child: ColoredBox(
                color: const Color(0xFF424242),
                child: LayoutBuilder(
                  builder: (context, cons) {
                    final fitW = math.min(cons.maxWidth - 24, (cons.maxHeight - 24) * doc.width / doc.height);
                    final w = math.max(100.0, fitW * zoom);
                    return PageView.builder(
                      controller: _pageController,
                      itemCount: doc.slides.length,
                      onPageChanged: (i) => setState(() => slide = i),
                      itemBuilder: (c, i) => SingleChildScrollView(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(minWidth: cons.maxWidth, minHeight: cons.maxHeight),
                            child: Center(
                              child: SelectionArea(
                                child: Material(
                                  elevation: 4,
                                  child: SlideView(doc: doc, slide: doc.slides[i], width: w, query: query),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            Material(
              color: Theme.of(context).colorScheme.surfaceContainer,
              child: SafeArea(
                top: false,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(tooltip: 'Previous slide', icon: const Icon(Icons.chevron_left), onPressed: slide > 0 ? () => _goToSlide(slide - 1) : null),
                    Text('Slide ${slide + 1} / ${doc.slides.length}'),
                    IconButton(
                      tooltip: 'Next slide',
                      icon: const Icon(Icons.chevron_right),
                      onPressed: slide < doc.slides.length - 1 ? () => _goToSlide(slide + 1) : null,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------------------ Excel

  double _colW(XlsxSheet sh, int c, double z) => ((sh.colWidths[c] ?? 8.43) * 7 + 5).clamp(20, 600) * z;

  Widget _cellWidget(XlsxCell? cell, double z, double rowH, {bool selected = false, bool match = false}) {
    return Container(
      height: rowH,
      padding: EdgeInsets.symmetric(horizontal: 3 * z),
      alignment: cell?.alignRight == true ? Alignment.centerRight : Alignment.centerLeft,
      decoration: BoxDecoration(
        color: match ? const Color(0xFFFFEB3B) : (cell?.fill ?? Colors.white),
        border: selected ? Border.all(color: const Color(0xFF217346), width: 2) : null,
      ),
      child: Text(
        cell?.text ?? '',
        maxLines: 1,
        overflow: TextOverflow.clip,
        softWrap: false,
        style: TextStyle(
          fontSize: 11 * z * 1.2,
          color: cell?.color ?? Colors.black,
          fontWeight: (cell?.bold ?? false) ? FontWeight.bold : FontWeight.normal,
        ),
      ),
    );
  }

  void _scrollToCell(int r, int c) {
    final sh = xlsx!.sheet(sheetIndex);
    final z = zoom;
    final rowH = 22 * z;
    var x = 0.0;
    for (var i = 0; i < c; i++) {
      x += _colW(sh, i, z);
    }
    if (_vScroll.hasClients) {
      _vScroll.jumpTo(math.min((r * rowH - 60).clamp(0, double.infinity), _vScroll.position.maxScrollExtent));
    }
    if (_hScroll.hasClients) {
      _hScroll.jumpTo(math.min((x - 60).clamp(0, double.infinity), _hScroll.position.maxScrollExtent));
    }
  }

  Widget _xlsxBody() {
    final wb = xlsx!;
    final sh = wb.sheet(sheetIndex);
    final z = zoom;
    final rowH = 22 * z;
    final headerW = 44 * z;
    final cols = math.max(sh.maxCol, 12) + 1;
    final rows = math.max(sh.maxRow, 40) + 1;
    final sel = selectedCell;
    final matchSet = _cellMatches.toSet();
    final selText = sel == null ? '' : (sh.cell(sel.$1, sel.$2)?.text ?? '');
    final scheme = Theme.of(context).colorScheme;

    return Column(
      children: [
        // "Formula bar": shows the selected cell so it can be read and copied.
        Material(
          color: scheme.surfaceContainerLow,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Row(
              children: [
                SizedBox(width: 56, child: Text(sel == null ? '' : '${colName(sel.$2)}${sel.$1 + 1}', style: const TextStyle(fontWeight: FontWeight.bold))),
                Expanded(child: SelectableText(selText.isEmpty ? 'Tap a cell to see and copy its content' : selText, maxLines: 2)),
                IconButton(
                  tooltip: 'Copy cell',
                  icon: const Icon(Icons.copy, size: 18),
                  onPressed: selText.isEmpty
                      ? null
                      : () {
                          Clipboard.setData(ClipboardData(text: selText));
                          AppController.instance.showMessage('Copied.');
                        },
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: TableView.builder(
            verticalDetails: ScrollableDetails.vertical(controller: _vScroll),
            horizontalDetails: ScrollableDetails.horizontal(controller: _hScroll),
            pinnedRowCount: 1,
            pinnedColumnCount: 1,
            columnCount: cols,
            rowCount: rows,
            columnBuilder: (c) => TableSpan(
              extent: FixedTableSpanExtent(c == 0 ? headerW : _colW(sh, c - 1, z)),
              foregroundDecoration: const TableSpanDecoration(border: TableSpanBorder(trailing: BorderSide(color: Color(0xFFD0D0D0), width: 0.5))),
            ),
            rowBuilder: (r) => TableSpan(
              extent: FixedTableSpanExtent(rowH),
              foregroundDecoration: const TableSpanDecoration(border: TableSpanBorder(trailing: BorderSide(color: Color(0xFFD0D0D0), width: 0.5))),
            ),
            cellBuilder: (context, v) {
              final r = v.row, c = v.column;
              if (r == 0 || c == 0) {
                final label = r == 0 && c == 0 ? '' : (r == 0 ? colName(c - 1) : '$r');
                return TableViewCell(
                  child: Container(
                    color: const Color(0xFFF0F0F0),
                    alignment: Alignment.center,
                    child: Text(label, style: TextStyle(fontSize: 11 * z, color: Colors.black54)),
                  ),
                );
              }
              final cell = sh.cell(r - 1, c - 1);
              final isSel = sel != null && sel.$1 == r - 1 && sel.$2 == c - 1;
              return TableViewCell(
                child: GestureDetector(
                  onTap: () => setState(() => selectedCell = (r - 1, c - 1)),
                  onLongPress: cell == null
                      ? null
                      : () {
                          setState(() => selectedCell = (r - 1, c - 1));
                          Clipboard.setData(ClipboardData(text: cell.text));
                          AppController.instance.showMessage('Copied.');
                        },
                  child: _cellWidget(cell, z, rowH, selected: isSel, match: matchSet.contains((r - 1, c - 1))),
                ),
              );
            },
          ),
        ),
        if (wb.sheets.length > 1)
          Material(
            color: scheme.surfaceContainer,
            child: SafeArea(
              top: false,
              child: SizedBox(
                height: 44,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  children: [
                    for (var i = 0; i < wb.sheets.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(wb.sheets[i].name),
                          selected: i == sheetIndex,
                          onSelected: (_) => setState(() {
                            sheetIndex = i;
                            selectedCell = null;
                            _cellMatches = [];
                            query = '';
                            searchController.clear();
                            if (_vScroll.hasClients) _vScroll.jumpTo(0);
                            if (_hScroll.hasClients) _hScroll.jumpTo(0);
                          }),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
