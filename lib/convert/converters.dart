import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:pdf/pdf.dart' as pp;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import '../services/bijoy.dart';
import '../services/doc_source.dart';
import 'ooxml_writer.dart';

typedef Progress = void Function(String message);

/// A file chosen by the user (name + bytes).
class InputFile {
  InputFile(this.name, this.bytes);
  final String name;
  final Uint8List bytes;
}

// ------------------------------------------------------------------ helpers

Future<ui.Image> _decode(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  return (await codec.getNextFrame()).image;
}

Future<Uint8List> _png(ui.Image img) async {
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

/// Makes any picked picture usable inside PDF/Office files (PNG or JPEG).
Future<EmbedImage> toEmbedImage(InputFile f) async {
  final img = await _decode(f.bytes);
  final lower = f.name.toLowerCase();
  try {
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return EmbedImage(f.bytes, img.width, img.height, ext: 'jpeg');
    if (lower.endsWith('.png')) return EmbedImage(f.bytes, img.width, img.height);
    return EmbedImage(await _png(img), img.width, img.height);
  } finally {
    img.dispose();
  }
}

/// Renders every page of a PDF to PNG.
Future<List<EmbedImage>> renderPdfPages(String path, {double scale = 2, Progress? progress}) async {
  final doc = await DocSource.openPdf(path);
  try {
    final out = <EmbedImage>[];
    for (final page in doc.pages) {
      progress?.call('Rendering page ${page.pageNumber} of ${doc.pages.length}…');
      final w = (page.width * scale).round(), h = (page.height * scale).round();
      final pdfImg = await page.render(
        width: w,
        height: h,
        fullWidth: w.toDouble(),
        fullHeight: h.toDouble(),
        backgroundColor: 0xFFFFFFFF,
      );
      if (pdfImg == null) continue;
      final img = await pdfImg.createImage();
      pdfImg.dispose();
      out.add(EmbedImage(await _png(img), img.width, img.height));
      img.dispose();
    }
    return out;
  } finally {
    await doc.dispose();
  }
}

/// Text of a page as rows of cells (cells are split where there is a big gap between words).
List<List<String>> _pageRows(PdfPageText t) {
  final rows = <List<String>>[];
  var cells = <String>[];
  final cell = StringBuffer();
  PdfRect? prev;
  final n = t.fullText.length < t.charRects.length ? t.fullText.length : t.charRects.length;

  void endCell() {
    final s = cell.toString().trim();
    cell.clear();
    if (s.isNotEmpty) cells.add(looksLikeBijoy(s) ? bijoyToUnicode(s) : s);
  }

  void endRow() {
    endCell();
    if (cells.isNotEmpty) rows.add(cells);
    cells = <String>[];
    prev = null;
  }

  for (var i = 0; i < n; i++) {
    final ch = t.fullText[i];
    if (ch == '\n' || ch == '\r') {
      endRow();
      continue;
    }
    final r = t.charRects[i];
    final p = prev;
    if (p != null) {
      final h = (p.top - p.bottom).abs();
      final sameLine = (r.bottom - p.bottom).abs() < h * 0.6;
      if (!sameLine) {
        endRow();
      } else if (r.left - p.right > h * 1.2) {
        endCell();
      }
    }
    cell.write(ch);
    if (ch.trim().isNotEmpty) prev = r;
  }
  endRow();
  return rows;
}

// ------------------------------------------------------------------ converters

Future<Uint8List> pdfToWord(String path, {Progress? progress}) async {
  final doc = await DocSource.openPdf(path);
  final items = <DocxItem>[];
  try {
    for (final page in doc.pages) {
      progress?.call('Reading page ${page.pageNumber} of ${doc.pages.length}…');
      if (items.isNotEmpty) items.add(DocxPageBreak());
      final rows = _pageRows(await page.loadStructuredText(ensureLoaded: true));
      if (rows.isEmpty) {
        // Scanned page (no text): keep it as a picture.
        final w = (page.width * 2).round(), h = (page.height * 2).round();
        final pi = await page.render(width: w, height: h, fullWidth: w.toDouble(), fullHeight: h.toDouble(), backgroundColor: 0xFFFFFFFF);
        if (pi != null) {
          final img = await pi.createImage();
          pi.dispose();
          items.add(DocxImage(EmbedImage(await _png(img), img.width, img.height)));
          img.dispose();
        }
        continue;
      }
      for (final r in rows) {
        items.add(DocxText(r.join('    ')));
      }
    }
  } finally {
    await doc.dispose();
  }
  progress?.call('Creating Word file…');
  return buildDocx(items);
}

Future<Uint8List> pdfToExcel(String path, {Progress? progress}) async {
  final doc = await DocSource.openPdf(path);
  final sheets = <(String, List<List<String>>)>[];
  try {
    for (final page in doc.pages) {
      progress?.call('Reading page ${page.pageNumber} of ${doc.pages.length}…');
      sheets.add(('Page ${page.pageNumber}', _pageRows(await page.loadStructuredText(ensureLoaded: true))));
    }
  } finally {
    await doc.dispose();
  }
  progress?.call('Creating Excel file…');
  return buildXlsx(sheets);
}

Future<Uint8List> pdfToPowerPoint(String path, {Progress? progress}) async {
  final pages = await renderPdfPages(path, scale: 2, progress: progress);
  if (pages.isEmpty) throw StateError('No pages');
  progress?.call('Creating PowerPoint file…');
  return buildPptx(pages);
}

/// One page: a PNG. Several pages: a ZIP with one PNG per page.
Future<(Uint8List, String ext)> pdfToImages(String path, {Progress? progress}) async {
  final pages = await renderPdfPages(path, scale: 2, progress: progress);
  if (pages.isEmpty) throw StateError('No pages');
  if (pages.length == 1) return (pages.first.bytes, 'png');
  progress?.call('Packing images…');
  final arc = Archive();
  for (var i = 0; i < pages.length; i++) {
    final b = pages[i].bytes;
    arc.addFile(ArchiveFile('page_${(i + 1).toString().padLeft(3, '0')}.png', b.length, b));
  }
  return (Uint8List.fromList(ZipEncoder().encode(arc)), 'zip');
}

Future<Uint8List> imagesToPdf(List<InputFile> files, {Progress? progress}) async {
  final doc = pw.Document();
  for (var i = 0; i < files.length; i++) {
    progress?.call('Adding picture ${i + 1} of ${files.length}…');
    final e = await toEmbedImage(files[i]);
    final landscape = e.width > e.height;
    final format = landscape ? pp.PdfPageFormat.a4.landscape : pp.PdfPageFormat.a4;
    final image = pw.MemoryImage(e.bytes);
    doc.addPage(pw.Page(
      pageFormat: format,
      margin: const pw.EdgeInsets.all(18),
      build: (_) => pw.Center(child: pw.Image(image, fit: pw.BoxFit.contain)),
    ));
  }
  progress?.call('Creating PDF…');
  return doc.save();
}

Future<Uint8List> imagesToWord(List<InputFile> files, {Progress? progress}) async {
  final items = <DocxItem>[];
  for (var i = 0; i < files.length; i++) {
    progress?.call('Adding picture ${i + 1} of ${files.length}…');
    if (i > 0) items.add(DocxPageBreak());
    items.add(DocxImage(await toEmbedImage(files[i])));
  }
  return buildDocx(items);
}

Future<Uint8List> imagesToPowerPoint(List<InputFile> files, {Progress? progress}) async {
  final slides = <EmbedImage>[];
  for (var i = 0; i < files.length; i++) {
    progress?.call('Adding picture ${i + 1} of ${files.length}…');
    slides.add(await toEmbedImage(files[i]));
  }
  return buildPptx(slides);
}
