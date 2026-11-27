import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../app_controller.dart';
import '../services/store.dart';
import '../services/bijoy.dart';
import '../widgets/grid_pages_layout.dart';
import 'bijoy_screen.dart';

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
  late final PdfDocumentRef docRef;
  PdfTextSearcher? searcher;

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
    docRef = PdfDocumentRefFile(widget.path, passwordProvider: _askPassword);
    store.addListener(_changed);
  }

  @override
  void dispose() {
    store.removeListener(_changed);
    searcher?.removeListener(_changed);
    searcher?.dispose();
    searchController.dispose();
    searchFocus.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<String?> _askPassword() async {
    final c = TextEditingController();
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

  void _runSearch(String text) {
    final s = searcher;
    if (s == null) return;
    if (text.trim().isEmpty) {
      s.resetTextSearch();
    } else {
      s.startTextSearch(text.trim(), caseInsensitive: true, goToFirstMatch: true);
    }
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
    try {
      final bytes = await File(widget.path).readAsBytes();
      await Printing.layoutPdf(name: name, onLayout: (_) async => bytes);
    } catch (_) {
      AppController.instance.showMessage('Could not print this file.');
    }
  }

  Future<void> share() async {
    try {
      await SharePlus.instance.share(ShareParams(files: [XFile(widget.path)], subject: name));
    } catch (_) {
      AppController.instance.showMessage('Could not share this file.');
    }
  }

  Future<void> showInFolder() async {
    if (Platform.isWindows) {
      await Process.run('explorer.exe', ['/select,', widget.path]);
    }
  }

  /// Ctrl+S: there are no edits yet (editing comes in the next update), so this saves a copy.
  Future<void> saveCopy() async {
    try {
      final target = await FilePicker.saveFile(
        dialogTitle: 'Save a copy',
        fileName: '${p.basenameWithoutExtension(widget.path)} (copy).pdf',
        mimeType: 'application/pdf',
        bytes: await File(widget.path).readAsBytes(),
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
    final f = File(widget.path);
    final size = f.existsSync() ? f.lengthSync() : 0;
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
      controller: controller,
      initialPageNumber: initialPage,
      params: PdfViewerParams(
        layoutStrategy: _layout,
        paging: single ? const PdfPaging() : null,
        backgroundColor: night ? const Color(0xFFBDBDBD) : const Color(0xFFE0E0E0),
        textSelectionParams: PdfTextSelectionParams(),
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

  Widget _thumbnails({required bool grid, VoidCallback? onPicked}) {
    return PdfDocumentViewBuilder(
      documentRef: docRef,
      builder: (context, document) {
        if (document == null) return const Center(child: CircularProgressIndicator());
        Widget item(int index) {
          final n = index + 1;
          final selected = n == page;
          return InkWell(
            onTap: () {
              goToPage(n);
              onPicked?.call();
            },
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Column(
                children: [
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: selected ? Theme.of(context).colorScheme.primary : Colors.black12,
                          width: selected ? 3 : 1,
                        ),
                      ),
                      child: PdfPageView(document: document, pageNumber: n, maximumDpi: 72),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text('$n', style: TextStyle(fontWeight: selected ? FontWeight.bold : FontWeight.normal)),
                ],
              ),
            ),
          );
        }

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
      },
    );
  }

  void _showThumbnailSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => SizedBox(
        height: MediaQuery.of(c).size.height * 0.7,
        child: _thumbnails(grid: true, onPicked: () => Navigator.pop(c)),
      ),
    );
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
                  if (s != null && s.hasMatches && s.pattern == v.trim()) {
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
      canPop: !searchOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && searchOpen) closeSearch();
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
                  case 'print':
                    printDoc();
                  case 'star':
                    store.toggleFavorite(widget.path);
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
                const PopupMenuItem(value: 'print', child: Text('Print')),
                PopupMenuItem(value: 'star', child: Text(fav ? 'Remove star' : 'Star this file')),
                const PopupMenuItem(value: 'info', child: Text('File info')),
              ],
            ),
          ],
        ),
        body: Column(
          children: [
            if (searchOpen) _searchBar(),
            Expanded(child: _viewer()),
          ],
        ),
        bottomNavigationBar: BottomAppBar(
          height: 64,
          padding: EdgeInsets.zero,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              IconButton(tooltip: 'Pages', icon: const Icon(Icons.grid_view), onPressed: _showThumbnailSheet),
              TextButton(
                onPressed: goToPageDialog,
                child: Text(pageCount == 0 ? '…' : '$page / $pageCount', style: const TextStyle(fontSize: 16)),
              ),
              IconButton(tooltip: 'Search', icon: const Icon(Icons.search), onPressed: openSearch),
              IconButton(
                tooltip: 'Night mode',
                icon: Icon(store.nightMode ? Icons.light_mode : Icons.dark_mode),
                onPressed: () => store.setNightMode(!store.nightMode),
              ),
            ],
          ),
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
                IconButton(tooltip: 'Search (Ctrl+F)', icon: const Icon(Icons.search), onPressed: openSearch),
                IconButton(tooltip: 'Copy selected text', icon: const Icon(Icons.copy), onPressed: copySelectedText),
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
                    if (v == 'copyuni') copySelectedAsUnicode();
                    if (v == 'bijoy') showBijoyPageText();
                    if (v == 'converter') BijoyScreen.open(context);
                  },
                  itemBuilder: (c) => const [
                    PopupMenuItem(value: 'bijoy', child: Text('Fix Bijoy text on this page')),
                    PopupMenuItem(value: 'copyuni', child: Text('Copy selected as Unicode (Bijoy fix)')),
                    PopupMenuItem(value: 'converter', child: Text('Bijoy ↔ Unicode converter')),
                    PopupMenuDivider(),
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
              Expanded(child: _viewer()),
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
