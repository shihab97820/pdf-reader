import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute;
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:pdf/pdf.dart' hide PdfDocument, PdfPage;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../editing/page_export.dart';

/// Adobe-style print dialog: printer, copies, page range, sizing, orientation,
/// paper size, colour, both-sides (manual flip), multiple pages per sheet,
/// print-as-image and a live preview. Everything shown here is applied to the
/// job that is sent to the printer.
Future<bool> showPrintDialog(
  BuildContext context, {
  required PdfDocument document,
  required String name,
  required int currentPage,
}) async {
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _PrintDialog(document: document, name: name, currentPage: currentPage),
  );
  return result ?? false;
}

enum _PagesMode { all, current, custom }

enum _Subset { all, odd, even }

enum _Sizing { fit, actual, shrink, custom }

enum _Orientation { auto, portrait, landscape }

enum _Sides { one, bothLong, bothShort }

class _PaperChoice {
  const _PaperChoice(this.name, this.format, [this.paper]);
  final String name;
  final PdfPageFormat format;
  final PrinterPaper? paper;
}

const _fallbackPapers = <_PaperChoice>[
  _PaperChoice('A4', PdfPageFormat.a4),
  _PaperChoice('A5', PdfPageFormat.a5),
  _PaperChoice('A3', PdfPageFormat.a3),
  _PaperChoice('Letter', PdfPageFormat.letter),
  _PaperChoice('Legal', PdfPageFormat.legal),
  _PaperChoice('Executive', PdfPageFormat(7.25 * PdfPageFormat.inch, 10.5 * PdfPageFormat.inch)),
  _PaperChoice('B5', PdfPageFormat(176 * PdfPageFormat.mm, 250 * PdfPageFormat.mm)),
  _PaperChoice('Envelope DL', PdfPageFormat(110 * PdfPageFormat.mm, 220 * PdfPageFormat.mm)),
];

class _PrintDialog extends StatefulWidget {
  const _PrintDialog({required this.document, required this.name, required this.currentPage});

  final PdfDocument document;
  final String name;
  final int currentPage;

  @override
  State<_PrintDialog> createState() => _PrintDialogState();
}

class _PrintDialogState extends State<_PrintDialog> {
  List<Printer> _printers = const [];
  Printer? _printer;
  List<_PaperChoice> _papers = _fallbackPapers;
  _PaperChoice _paper = _fallbackPapers.first;
  bool _loadingPrinters = true;
  bool _printing = false;
  String? _status;

  int _copies = 1;
  bool _collate = true;
  _PagesMode _pagesMode = _PagesMode.all;
  final _rangeController = TextEditingController();
  _Subset _subset = _Subset.all;
  bool _reverse = false;

  _Sizing _sizing = _Sizing.fit;
  double _customScale = 100;
  _Orientation _orientation = _Orientation.auto;
  _Sides _sides = _Sides.one;
  bool _grayscale = false;
  int _perSheet = 1;
  bool _sheetBorder = false;
  bool _printAsImage = false;
  int _imageDpi = 300;

  Uint8List? _previewPng;
  int get _pageCount => widget.document.pages.length;

  @override
  void initState() {
    super.initState();
    _loadPrinters();
    _loadPreview();
    _restoreSettings();
  }

  @override
  void dispose() {
    _rangeController.dispose();
    super.dispose();
  }

  Future<void> _restoreSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() {
        _copies = (prefs.getInt('print.copies') ?? 1).clamp(1, 999);
        _collate = prefs.getBool('print.collate') ?? true;
        _grayscale = prefs.getBool('print.grayscale') ?? false;
        _perSheet = prefs.getInt('print.perSheet') ?? 1;
        _sizing = _Sizing.values[prefs.getInt('print.sizing') ?? 0];
        _orientation = _Orientation.values[prefs.getInt('print.orientation') ?? 0];
        _sides = _Sides.values[prefs.getInt('print.sides') ?? 0];
      });
    } catch (_) {}
  }

  Future<void> _saveSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('print.copies', _copies);
      await prefs.setBool('print.collate', _collate);
      await prefs.setBool('print.grayscale', _grayscale);
      await prefs.setInt('print.perSheet', _perSheet);
      await prefs.setInt('print.sizing', _sizing.index);
      await prefs.setInt('print.orientation', _orientation.index);
      await prefs.setInt('print.sides', _sides.index);
      if (_printer != null) await prefs.setString('print.printer', _printer!.url);
      await prefs.setString('print.paper', _paper.name);
    } catch (_) {}
  }

  Future<void> _loadPrinters() async {
    try {
      final info = await Printing.info();
      final printers = info.canListPrinters ? await Printing.listPrinters() : <Printer>[];
      if (!mounted) return;
      final prefs = await SharedPreferences.getInstance();
      final savedUrl = prefs.getString('print.printer');
      Printer? chosen;
      for (final p in printers) {
        if (p.url == savedUrl) chosen = p;
      }
      chosen ??= printers.where((p) => p.isDefault).firstOrNull ?? printers.firstOrNull;
      setState(() {
        _printers = printers;
        _printer = chosen;
        _loadingPrinters = false;
      });
      if (chosen != null) await _loadPapers(chosen);
    } catch (_) {
      if (mounted) setState(() => _loadingPrinters = false);
    }
  }

  Future<void> _loadPapers(Printer printer) async {
    try {
      final info = await Printing.info();
      if (!info.canListPaperSizes) return;
      final papers = await Printing.listPaperSizes(printer);
      if (!mounted || papers.isEmpty) return;
      final choices = [for (final p in papers) _PaperChoice(p.name, p.format, p)];
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString('print.paper');
      _PaperChoice chosen = choices.firstWhere(
        (c) => c.name == saved,
        orElse: () => choices.firstWhere(
          (c) => c.name.toLowerCase().contains('a4'),
          orElse: () => choices.first,
        ),
      );
      setState(() {
        _papers = choices;
        _paper = chosen;
      });
    } catch (_) {
      // Keep the built-in paper list.
    }
  }

  Future<void> _loadPreview() async {
    try {
      final page = widget.document.pages[(widget.currentPage - 1).clamp(0, _pageCount - 1)];
      final scale = 420 / math.max(page.width, page.height);
      final w = (page.width * scale).round().clamp(1, 420);
      final h = (page.height * scale).round().clamp(1, 420);
      final rendered = await page.render(
        width: w,
        height: h,
        fullWidth: w.toDouble(),
        fullHeight: h.toDouble(),
        backgroundColor: 0xFFFFFFFF,
      );
      if (rendered == null) return;
      final image = await rendered.createImage();
      rendered.dispose();
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (mounted && data != null) {
        setState(() => _previewPng = data.buffer.asUint8List());
      }
    } catch (_) {}
  }

  /// Page numbers (1-based) in print order, before copies are applied.
  List<int>? _selectedPages() {
    List<int> pages;
    switch (_pagesMode) {
      case _PagesMode.all:
        pages = [for (var i = 1; i <= _pageCount; i++) i];
      case _PagesMode.current:
        pages = [widget.currentPage.clamp(1, _pageCount)];
      case _PagesMode.custom:
        final parsed = _parseRange(_rangeController.text);
        if (parsed == null || parsed.isEmpty) return null;
        pages = parsed;
    }
    switch (_subset) {
      case _Subset.all:
        break;
      case _Subset.odd:
        pages = pages.where((p) => p.isOdd).toList();
      case _Subset.even:
        pages = pages.where((p) => p.isEven).toList();
    }
    if (_reverse) pages = pages.reversed.toList();
    return pages.isEmpty ? null : pages;
  }

  List<int>? _parseRange(String text) {
    final out = <int>[];
    for (final part in text.split(',')) {
      final t = part.trim();
      if (t.isEmpty) continue;
      final dash = t.split('-');
      if (dash.length == 1) {
        final n = int.tryParse(dash[0].trim());
        if (n == null || n < 1 || n > _pageCount) return null;
        out.add(n);
      } else if (dash.length == 2) {
        final a = int.tryParse(dash[0].trim());
        final b = int.tryParse(dash[1].trim());
        if (a == null || b == null || a < 1 || b > _pageCount || a > b) return null;
        out.addAll([for (var i = a; i <= b; i++) i]);
      } else {
        return null;
      }
    }
    return out;
  }

  /// Applies copies + collate to a page sequence.
  List<int> _withCopies(List<int> pages) {
    if (_copies <= 1) return pages;
    if (_collate) {
      return [for (var c = 0; c < _copies; c++) ...pages];
    }
    return [for (final p in pages) for (var c = 0; c < _copies; c++) p];
  }

  PdfPageFormat get _format {
    var f = _paper.format;
    final page = widget.document.pages[(widget.currentPage - 1).clamp(0, _pageCount - 1)];
    final landscape = switch (_orientation) {
      _Orientation.portrait => false,
      _Orientation.landscape => true,
      _Orientation.auto => page.width > page.height,
    };
    if (landscape && f.width < f.height) f = f.landscape;
    if (!landscape && f.width > f.height) f = f.portrait;
    return f;
  }

  int get _sheetCount {
    final pages = _selectedPages();
    if (pages == null) return 0;
    final sheets = (pages.length / _perSheet).ceil();
    return sheets * _copies;
  }

  Future<void> _print() async {
    final pages = _selectedPages();
    if (pages == null) {
      setState(() => _status = 'Page range is not valid. Example: 1-5, 8, 11-13');
      return;
    }
    await _saveSettings();
    setState(() {
      _printing = true;
      _status = 'Preparing pages…';
    });
    try {
      final sequence = _withCopies(pages);
      final sheets = await _buildSheets(sequence);
      if (_sides == _Sides.one || sheets.length < 2) {
        await _send(sheets);
      } else {
        // Manual both-sides: front sides first, then flip the stack.
        final fronts = [for (var i = 0; i < sheets.length; i += 2) sheets[i]];
        final backs = [for (var i = 1; i < sheets.length; i += 2) sheets[i]];
        await _send(fronts);
        if (!mounted) return;
        final flip = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (c) => AlertDialog(
            title: const Text('Print the other side'),
            content: Text(
              _sides == _Sides.bothLong
                  ? 'Take the printed sheets, flip them over on the long edge, and put them back in the paper tray. Then press Continue.'
                  : 'Take the printed sheets, flip them over on the short edge, and put them back in the paper tray. Then press Continue.',
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Stop here')),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Continue')),
            ],
          ),
        );
        if (flip == true) await _send(backs.reversed.toList());
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _printing = false;
          _status = 'Could not print this file. ($e)';
        });
      }
    }
  }

  /// Builds one PDF per physical sheet side.
  Future<List<Uint8List>> _buildSheets(List<int> sequence) async {
    final vectorPath = _perSheet == 1 && !_grayscale && !_printAsImage && _sizing == _Sizing.fit;
    if (vectorPath) {
      // Keep the original page content (real text) exactly as Adobe does.
      return [await pagesToPdf(widget.document, sequence)];
    }
    final sheets = <Uint8List>[];
    for (var i = 0; i < sequence.length; i += _perSheet) {
      final group = sequence.sublist(i, math.min(i + _perSheet, sequence.length));
      sheets.add(await _renderSheet(group));
      if (mounted) {
        setState(() => _status = 'Preparing sheet ${sheets.length}…');
      }
    }
    return sheets;
  }

  (int, int) get _grid => switch (_perSheet) {
        2 => (2, 1),
        4 => (2, 2),
        6 => (3, 2),
        9 => (3, 3),
        16 => (4, 4),
        _ => (1, 1),
      };

  Future<Uint8List> _renderSheet(List<int> group) async {
    final format = _format;
    final (cols, rows) = _grid;
    final margin = 18.0; // 1/4 inch printable margin, like Adobe "Fit"
    final cellW = (format.width - margin * 2) / cols;
    final cellH = (format.height - margin * 2) / rows;
    final dpi = _printAsImage ? _imageDpi : 200;

    final images = <pw.MemoryImage>[];
    final sizes = <(double, double)>[];
    for (final n in group) {
      final page = widget.document.pages[n - 1];
      final scale = dpi / 72;
      var w = (page.width * scale).round();
      var h = (page.height * scale).round();
      const maxSide = 3500;
      if (w > maxSide || h > maxSide) {
        final k = maxSide / math.max(w, h);
        w = (w * k).round();
        h = (h * k).round();
      }
      final rendered = await page.render(
        width: w,
        height: h,
        fullWidth: w.toDouble(),
        fullHeight: h.toDouble(),
        backgroundColor: 0xFFFFFFFF,
      );
      if (rendered == null) throw StateError('Could not render page $n');
      final image = await rendered.createImage();
      rendered.dispose();
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      final iw = image.width, ih = image.height;
      image.dispose();
      var jpg = await compute(
        _encodeSheetJpg,
        (Uint8List.fromList(data!.buffer.asUint8List()), iw, ih, _grayscale),
      );
      images.add(pw.MemoryImage(jpg));
      sizes.add((page.width, page.height));
    }

    final doc = pw.Document();
    doc.addPage(
      pw.Page(
        pageFormat: format,
        margin: pw.EdgeInsets.all(margin),
        build: (context) => pw.GridView(
          crossAxisCount: cols,
          childAspectRatio: cellW / cellH,
          children: [
            for (var i = 0; i < cols * rows; i++)
              if (i < images.length)
                pw.Container(
                  decoration: _sheetBorder
                      ? pw.BoxDecoration(border: pw.Border.all(color: PdfColors.grey, width: 0.5))
                      : null,
                  alignment: pw.Alignment.center,
                  child: pw.Image(
                    images[i],
                    width: _placedWidth(sizes[i], cellW, cellH),
                    height: _placedHeight(sizes[i], cellW, cellH),
                    fit: pw.BoxFit.contain,
                  ),
                )
              else
                pw.SizedBox(),
          ],
        ),
      ),
    );
    return doc.save();
  }

  double _placedScale((double, double) page, double cellW, double cellH) {
    final fit = math.min(cellW / page.$1, cellH / page.$2);
    return switch (_sizing) {
      _Sizing.fit => fit,
      _Sizing.actual => 1.0,
      _Sizing.shrink => math.min(1.0, fit),
      _Sizing.custom => _customScale / 100,
    };
  }

  double _placedWidth((double, double) page, double cellW, double cellH) =>
      math.min(cellW, page.$1 * _placedScale(page, cellW, cellH));

  double _placedHeight((double, double) page, double cellW, double cellH) =>
      math.min(cellH, page.$2 * _placedScale(page, cellW, cellH));

  Future<void> _send(List<Uint8List> sheets) async {
    // Join sheet sides into one job so the printer keeps the order.
    final bytes = sheets.length == 1 ? sheets.single : await _joinPdfs(sheets);
    final printer = _printer;
    if (printer != null) {
      await Printing.directPrintPdf(
        printer: printer,
        name: widget.name,
        format: _format,
        dynamicLayout: false,
        paper: _paper.paper,
        onLayout: (_) async => bytes,
      );
    } else {
      await Printing.layoutPdf(
        name: widget.name,
        format: _format,
        dynamicLayout: false,
        onLayout: (_) async => bytes,
      );
    }
  }

  Future<Uint8List> _joinPdfs(List<Uint8List> parts) async {
    final out = await PdfDocument.createNew(
      sourceName: 'print-job-${DateTime.now().microsecondsSinceEpoch}',
    );
    final docs = <PdfDocument>[];
    try {
      final pages = <PdfPage>[];
      for (final part in parts) {
        final doc = await PdfDocument.openData(
          part,
          sourceName: 'print-part-${docs.length}-${DateTime.now().microsecondsSinceEpoch}',
        );
        docs.add(doc);
        pages.addAll(doc.pages);
      }
      out.pages = pages;
      return await out.encodePdf();
    } finally {
      await out.dispose();
      for (final d in docs) {
        await d.dispose();
      }
    }
  }

  // ------------------------------------------------------------------- UI

  static const _ink = Color(0xFF262626);
  static const _grey = Color(0xFF595959);
  static const _line = Color(0xFFD6D6D6);
  static const _accent = Color(0xFF2B579A);

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final wide = size.width > 760;
    final light = ThemeData(
      brightness: Brightness.light,
      colorScheme: ColorScheme.fromSeed(seedColor: _accent, brightness: Brightness.light),
      useMaterial3: true,
    );
    return Theme(
      data: light,
      child: Dialog(
        backgroundColor: Colors.white,
        insetPadding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 1040, maxHeight: size.height - 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text('Print',
                          style: const TextStyle(
                              fontSize: 22, fontWeight: FontWeight.w300, color: _ink)),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: _grey),
                      onPressed: _printing ? null : () => Navigator.pop(context, false),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: wide
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(width: 400, child: _settings()),
                          const VerticalDivider(width: 1, color: _line),
                          Expanded(child: _preview()),
                        ],
                      )
                    : SingleChildScrollView(
                        child: Column(children: [_settings(shrink: true), _preview()]),
                      ),
              ),
              const Divider(height: 1, color: _line),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 16, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _status ?? '$_sheetCount sheet(s) • $_pageCount page(s) in file',
                        style: const TextStyle(fontSize: 12, color: _grey),
                      ),
                    ),
                    TextButton(
                      onPressed: _printing ? null : () => Navigator.pop(context, false),
                      child: const Text('Cancel'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _preview() {
    final format = _format;
    final (cols, rows) = _grid;
    return Container(
      color: const Color(0xFFF3F3F3),
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Flexible(
            child: AspectRatio(
              aspectRatio: format.width / format.height,
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border.all(color: _line),
                  boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 10)],
                ),
                padding: const EdgeInsets.all(10),
                child: GridView.count(
                  crossAxisCount: cols,
                  childAspectRatio: (format.width / cols) / (format.height / rows),
                  physics: const NeverScrollableScrollPhysics(),
                  children: [
                    for (var i = 0; i < cols * rows; i++)
                      Container(
                        margin: const EdgeInsets.all(2),
                        decoration: _sheetBorder
                            ? BoxDecoration(border: Border.all(color: Colors.grey))
                            : null,
                        child: _previewPng == null
                            ? const Center(child: Icon(Icons.description_outlined, color: _grey))
                            : ColorFiltered(
                                colorFilter: _grayscale
                                    ? const ColorFilter.matrix([
                                        0.2126, 0.7152, 0.0722, 0, 0,
                                        0.2126, 0.7152, 0.0722, 0, 0,
                                        0.2126, 0.7152, 0.0722, 0, 0,
                                        0, 0, 0, 1, 0,
                                      ])
                                    : const ColorFilter.mode(Colors.transparent, BlendMode.dst),
                                child: Image.memory(_previewPng!, fit: BoxFit.contain),
                              ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            '${_paper.name} • ${format.width > format.height ? 'Landscape' : 'Portrait'} • '
            '${_grayscale ? 'Black & white' : 'Colour'}',
            style: const TextStyle(fontSize: 12, color: _grey),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _row(IconData icon, String title, String subtitle, Widget control) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(color: _line),
          borderRadius: BorderRadius.circular(4),
          color: Colors.white,
        ),
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Icon(icon, size: 30, color: _accent),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w600, color: _ink)),
                  Text(subtitle, style: const TextStyle(fontSize: 11.5, color: _grey)),
                  const SizedBox(height: 4),
                  control,
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _drop<T>(T value, List<DropdownMenuItem<T>> items, ValueChanged<T?> onChanged) {
    return DropdownButtonHideUnderline(
      child: DropdownButton<T>(
        value: value,
        isExpanded: true,
        isDense: true,
        style: const TextStyle(fontSize: 13.5, color: _ink),
        items: items,
        onChanged: onChanged,
      ),
    );
  }

  Widget _settings({bool shrink = false}) {
    final body = Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 92,
                height: 76,
                child: OutlinedButton(
                  onPressed: _printing ? null : _print,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _ink,
                    side: const BorderSide(color: _line),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _printing
                          ? const SizedBox(
                              width: 26, height: 26,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.print, size: 30, color: _accent),
                      const SizedBox(height: 4),
                      const Text('Print', style: TextStyle(fontSize: 13)),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Copies:',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: _ink)),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        SizedBox(
                          width: 64,
                          child: TextFormField(
                            key: ValueKey(_copies),
                            initialValue: '$_copies',
                            keyboardType: TextInputType.number,
                            textAlign: TextAlign.center,
                            decoration: const InputDecoration(
                                border: OutlineInputBorder(), isDense: true),
                            onChanged: (v) {
                              final n = int.tryParse(v);
                              if (n != null && n >= 1 && n <= 999) setState(() => _copies = n);
                            },
                          ),
                        ),
                        Column(
                          children: [
                            InkWell(
                              onTap: _copies < 999 ? () => setState(() => _copies++) : null,
                              child: const Icon(Icons.arrow_drop_up, size: 20, color: _grey),
                            ),
                            InkWell(
                              onTap: _copies > 1 ? () => setState(() => _copies--) : null,
                              child: const Icon(Icons.arrow_drop_down, size: 20, color: _grey),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          const Text('Printer',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: _ink)),
          const SizedBox(height: 6),
          if (_loadingPrinters)
            const LinearProgressIndicator()
          else if (_printers.isEmpty)
            const Text('No printer found — the system print window will open instead.',
                style: TextStyle(fontSize: 12.5, color: _grey))
          else
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: _line),
                borderRadius: BorderRadius.circular(4),
              ),
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
              child: Row(
                children: [
                  const Icon(Icons.print_outlined, size: 28, color: _accent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _drop<Printer>(
                          _printer!,
                          [
                            for (final p in _printers)
                              DropdownMenuItem(
                                value: p,
                                child: Text(
                                  '${p.name}${p.isDefault ? ' (default)' : ''}',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          (p) {
                            if (p == null) return;
                            setState(() => _printer = p);
                            _loadPapers(p);
                          },
                        ),
                        Text(
                          _printer!.isAvailable ? 'Ready' : 'Offline',
                          style: TextStyle(
                              fontSize: 11.5,
                              color: _printer!.isAvailable
                                  ? const Color(0xFF2E7D32)
                                  : Colors.red),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 14),
          const Text('Settings',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: _ink)),
          const SizedBox(height: 8),
          _row(
            Icons.description_outlined,
            switch (_pagesMode) {
              _PagesMode.all => 'Print All Pages',
              _PagesMode.current => 'Print Current Page',
              _PagesMode.custom => 'Custom Print',
            },
            switch (_pagesMode) {
              _PagesMode.all => 'Print the entire document',
              _PagesMode.current => 'Print page ${widget.currentPage} only',
              _PagesMode.custom => 'Print the pages you type below',
            },
            _drop<_PagesMode>(
              _pagesMode,
              const [
                DropdownMenuItem(value: _PagesMode.all, child: Text('Print All Pages')),
                DropdownMenuItem(value: _PagesMode.current, child: Text('Print Current Page')),
                DropdownMenuItem(value: _PagesMode.custom, child: Text('Custom Print')),
              ],
              (v) => setState(() => _pagesMode = v ?? _PagesMode.all),
            ),
          ),
          if (_pagesMode == _PagesMode.custom)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  const Text('Pages:', style: TextStyle(fontSize: 13, color: _ink)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _rangeController,
                      decoration: InputDecoration(
                        border: const OutlineInputBorder(),
                        isDense: true,
                        hintText: 'e.g. 1-5, 8, 11-13',
                        helperText: 'File has $_pageCount pages',
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ],
              ),
            ),
          _row(
            Icons.filter_alt_outlined,
            'Page Subset',
            'All, odd or even pages in the range',
            Row(
              children: [
                Expanded(
                  child: _drop<_Subset>(
                    _subset,
                    const [
                      DropdownMenuItem(value: _Subset.all, child: Text('All pages in range')),
                      DropdownMenuItem(value: _Subset.odd, child: Text('Odd pages only')),
                      DropdownMenuItem(value: _Subset.even, child: Text('Even pages only')),
                    ],
                    (v) => setState(() => _subset = v ?? _Subset.all),
                  ),
                ),
                Checkbox(
                  value: _reverse,
                  onChanged: (v) => setState(() => _reverse = v ?? false),
                ),
                const Text('Reverse', style: TextStyle(fontSize: 12.5, color: _ink)),
              ],
            ),
          ),
          _row(
            Icons.flip_outlined,
            switch (_sides) {
              _Sides.one => 'Print One Sided',
              _Sides.bothLong => 'Print on Both Sides',
              _Sides.bothShort => 'Print on Both Sides',
            },
            switch (_sides) {
              _Sides.one => 'Only print on one side of the page',
              _Sides.bothLong => 'Flip pages on long edge',
              _Sides.bothShort => 'Flip pages on short edge',
            },
            _drop<_Sides>(
              _sides,
              const [
                DropdownMenuItem(value: _Sides.one, child: Text('Print One Sided')),
                DropdownMenuItem(
                    value: _Sides.bothLong, child: Text('Both sides — flip on long edge')),
                DropdownMenuItem(
                    value: _Sides.bothShort, child: Text('Both sides — flip on short edge')),
              ],
              (v) => setState(() => _sides = v ?? _Sides.one),
            ),
          ),
          _row(
            Icons.sort_outlined,
            _collate ? 'Collated' : 'Uncollated',
            _collate ? '1,2,3   1,2,3   1,2,3' : '1,1,1   2,2,2   3,3,3',
            _drop<bool>(
              _collate,
              const [
                DropdownMenuItem(value: true, child: Text('Collated')),
                DropdownMenuItem(value: false, child: Text('Uncollated')),
              ],
              (v) => setState(() => _collate = v ?? true),
            ),
          ),
          _row(
            Icons.stay_current_portrait_outlined,
            switch (_orientation) {
              _Orientation.auto => 'Auto Orientation',
              _Orientation.portrait => 'Portrait Orientation',
              _Orientation.landscape => 'Landscape Orientation',
            },
            'How the page sits on the sheet',
            _drop<_Orientation>(
              _orientation,
              const [
                DropdownMenuItem(value: _Orientation.auto, child: Text('Auto portrait/landscape')),
                DropdownMenuItem(value: _Orientation.portrait, child: Text('Portrait Orientation')),
                DropdownMenuItem(
                    value: _Orientation.landscape, child: Text('Landscape Orientation')),
              ],
              (v) => setState(() => _orientation = v ?? _Orientation.auto),
            ),
          ),
          _row(
            Icons.note_outlined,
            _paper.name,
            '${(_paper.format.width / 72 * 2.54).toStringAsFixed(1)} cm x '
                '${(_paper.format.height / 72 * 2.54).toStringAsFixed(1)} cm',
            _drop<_PaperChoice>(
              _paper,
              [
                for (final p in _papers)
                  DropdownMenuItem(value: p, child: Text(p.name, overflow: TextOverflow.ellipsis)),
              ],
              (v) => setState(() => _paper = v ?? _paper),
            ),
          ),
          _row(
            Icons.fit_screen_outlined,
            switch (_sizing) {
              _Sizing.fit => 'Fit',
              _Sizing.actual => 'Actual Size',
              _Sizing.shrink => 'Shrink Oversized Pages',
              _Sizing.custom => 'Custom Scale: ${_customScale.round()}%',
            },
            'Page sizing and handling',
            Column(
              children: [
                _drop<_Sizing>(
                  _sizing,
                  const [
                    DropdownMenuItem(value: _Sizing.fit, child: Text('Fit')),
                    DropdownMenuItem(value: _Sizing.actual, child: Text('Actual Size')),
                    DropdownMenuItem(value: _Sizing.shrink, child: Text('Shrink Oversized Pages')),
                    DropdownMenuItem(value: _Sizing.custom, child: Text('Custom Scale')),
                  ],
                  (v) => setState(() => _sizing = v ?? _Sizing.fit),
                ),
                if (_sizing == _Sizing.custom)
                  Slider(
                    value: _customScale,
                    min: 10,
                    max: 200,
                    divisions: 190,
                    label: '${_customScale.round()}%',
                    onChanged: (v) => setState(() => _customScale = v),
                  ),
              ],
            ),
          ),
          _row(
            Icons.palette_outlined,
            _grayscale ? 'Black & White' : 'Colour',
            _grayscale ? 'Print in grayscale' : 'Print in full colour',
            _drop<bool>(
              _grayscale,
              const [
                DropdownMenuItem(value: false, child: Text('Colour')),
                DropdownMenuItem(value: true, child: Text('Black & White')),
              ],
              (v) => setState(() => _grayscale = v ?? false),
            ),
          ),
          _row(
            Icons.grid_view_outlined,
            '$_perSheet Page${_perSheet == 1 ? '' : 's'} Per Sheet',
            'Multiple pages on one sheet',
            Row(
              children: [
                Expanded(
                  child: _drop<int>(
                    _perSheet,
                    const [
                      DropdownMenuItem(value: 1, child: Text('1 Page Per Sheet')),
                      DropdownMenuItem(value: 2, child: Text('2 Pages Per Sheet')),
                      DropdownMenuItem(value: 4, child: Text('4 Pages Per Sheet')),
                      DropdownMenuItem(value: 6, child: Text('6 Pages Per Sheet')),
                      DropdownMenuItem(value: 9, child: Text('9 Pages Per Sheet')),
                      DropdownMenuItem(value: 16, child: Text('16 Pages Per Sheet')),
                    ],
                    (v) => setState(() => _perSheet = v ?? 1),
                  ),
                ),
                Checkbox(
                  value: _sheetBorder,
                  onChanged:
                      _perSheet > 1 ? (v) => setState(() => _sheetBorder = v ?? false) : null,
                ),
                const Text('Border', style: TextStyle(fontSize: 12.5, color: _ink)),
              ],
            ),
          ),
          _row(
            Icons.image_outlined,
            'Print as Image',
            'Use when a page prints wrong or blank',
            Row(
              children: [
                Checkbox(
                  value: _printAsImage,
                  onChanged: (v) => setState(() => _printAsImage = v ?? false),
                ),
                const Text('Print as image', style: TextStyle(fontSize: 13, color: _ink)),
                if (_printAsImage) ...[
                  const SizedBox(width: 12),
                  Expanded(
                    child: _drop<int>(
                      _imageDpi,
                      const [
                        DropdownMenuItem(value: 150, child: Text('150 dpi')),
                        DropdownMenuItem(value: 300, child: Text('300 dpi')),
                        DropdownMenuItem(value: 600, child: Text('600 dpi')),
                      ],
                      (v) => setState(() => _imageDpi = v ?? 300),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
    return shrink ? body : SingleChildScrollView(child: body);
  }
}

Uint8List _encodeSheetJpg((Uint8List, int, int, bool) a) {
  var image = img.Image.fromBytes(width: a.$2, height: a.$3, bytes: a.$1.buffer, numChannels: 4);
  if (a.$4) image = img.grayscale(image);
  return img.encodeJpg(image, quality: 92);
}
