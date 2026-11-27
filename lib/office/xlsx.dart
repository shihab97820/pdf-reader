import 'package:material_ui/material_ui.dart';
import 'package:xml/xml.dart';

import '../services/bijoy.dart';
import 'ooxml.dart';

class XlsxCell {
  XlsxCell(this.text, {this.bold = false, this.color, this.fill, this.alignRight = false});
  final String text;
  final bool bold;
  final Color? color;
  final Color? fill;
  final bool alignRight;
}

class XlsxSheet {
  XlsxSheet(this.name);
  final String name;
  final Map<int, Map<int, XlsxCell>> rows = {}; // row -> col -> cell (0-based)
  final Map<int, double> colWidths = {}; // in characters
  int maxRow = 0, maxCol = 0;
  bool loaded = false;
  String? partPath;

  XlsxCell? cell(int r, int c) => rows[r]?[c];
}

class XlsxWorkbook {
  XlsxWorkbook(this.sheets, this._loader);
  final List<XlsxSheet> sheets;
  final void Function(XlsxSheet) _loader;

  XlsxSheet sheet(int i) {
    final s = sheets[i];
    if (!s.loaded) _loader(s);
    return s;
  }
}

String colName(int c) {
  var n = c + 1;
  var s = '';
  while (n > 0) {
    final m = (n - 1) % 26;
    s = String.fromCharCode(65 + m) + s;
    n = (n - 1) ~/ 26;
  }
  return s;
}

(int, int)? parseRef(String ref) {
  final m = RegExp(r'^([A-Z]+)(\d+)$').firstMatch(ref.toUpperCase().replaceAll(r'$', ''));
  if (m == null) return null;
  var col = 0;
  for (final ch in m.group(1)!.codeUnits) {
    col = col * 26 + (ch - 64);
  }
  return (int.parse(m.group(2)!) - 1, col - 1);
}

class _Xf {
  _Xf(this.numFmt, this.fontId, this.fillId, this.alignRight);
  final int numFmt;
  final int fontId;
  final int fillId;
  final bool alignRight;
}

class _Font {
  _Font(this.bold, this.color, this.name);
  final bool bold;
  final Color? color;
  final String name;
}

Color? _argb(XmlElement? c) {
  final v = attr(c, 'rgb');
  if (v == null) return null;
  final n = int.tryParse(v.length == 8 ? v : 'FF$v', radix: 16);
  return n == null ? null : Color(n);
}

class XlsxParser {
  XlsxParser(this.pkg);
  final OoxmlPackage pkg;
  final List<String> _shared = [];
  final List<bool> _sharedBijoy = [];
  final List<_Xf> _xfs = [];
  final List<_Font> _fonts = [];
  final List<Color?> _fills = [];
  final Map<int, String> _numFmts = {};

  static Future<XlsxWorkbook> load(String path) async {
    final pkg = await OoxmlPackage.open(path);
    return XlsxParser(pkg)._parse();
  }

  XlsxWorkbook _parse() {
    final wb = pkg.xml('xl/workbook.xml');
    if (wb == null) throw const FormatException('Not an Excel workbook');
    final rels = pkg.rels('xl/workbook.xml');
    _loadStyles();
    _loadShared();
    final sheets = <XlsxSheet>[];
    for (final s in desc(wb.rootElement, 'sheet')) {
      final name = attr(s, 'name') ?? 'Sheet${sheets.length + 1}';
      final id = attr(s, 'id');
      final sh = XlsxSheet(name)..partPath = id == null ? null : rels[id];
      if (attr(s, 'state') == 'hidden') continue;
      sheets.add(sh);
    }
    if (sheets.isEmpty) throw const FormatException('No sheets');
    return XlsxWorkbook(sheets, _loadSheet);
  }

  void _loadStyles() {
    final st = pkg.xml('xl/styles.xml');
    if (st == null) return;
    for (final f in desc(st.rootElement, 'numFmt')) {
      final id = attrInt(f, 'numFmtId');
      final code = attr(f, 'formatCode');
      if (id != null && code != null) _numFmts[id] = code;
    }
    final fonts = kid(st.rootElement, 'fonts');
    for (final f in kids(fonts, 'font')) {
      _fonts.add(_Font(kid(f, 'b') != null && flagOn(kid(f, 'b')), _argb(kid(f, 'color')), attr(kid(f, 'name'), 'val') ?? ''));
    }
    final fills = kid(st.rootElement, 'fills');
    for (final f in kids(fills, 'fill')) {
      final pf = kid(f, 'patternFill');
      final type = attr(pf, 'patternType');
      _fills.add(type == 'solid' ? _argb(kid(pf, 'fgColor')) : null);
    }
    final xfs = kid(st.rootElement, 'cellXfs');
    for (final x in kids(xfs, 'xf')) {
      final h = attr(kid(x, 'alignment'), 'horizontal');
      _xfs.add(_Xf(attrInt(x, 'numFmtId') ?? 0, attrInt(x, 'fontId') ?? 0, attrInt(x, 'fillId') ?? 0, h == 'right'));
    }
  }

  bool _fontIsBijoy(String name) => name.toUpperCase().contains('MJ') || name.toLowerCase().contains('sutonny');

  void _loadShared() {
    final ss = pkg.xml('xl/sharedStrings.xml');
    if (ss == null) return;
    for (final si in kids(ss.rootElement, 'si')) {
      final buf = StringBuffer();
      var bijoy = false;
      final t = kid(si, 't');
      if (t != null) buf.write(t.innerText);
      for (final r in kids(si, 'r')) {
        final rf = attr(path(r, ['rPr', 'rFont']), 'val') ?? '';
        if (_fontIsBijoy(rf)) bijoy = true;
        buf.write(kid(r, 't')?.innerText ?? '');
      }
      _shared.add(buf.toString());
      _sharedBijoy.add(bijoy);
    }
  }

  bool _isDateFmt(int id) {
    if ((id >= 14 && id <= 22) || (id >= 45 && id <= 47)) return true;
    final code = _numFmts[id];
    if (code == null) return false;
    final c = code.replaceAll(RegExp(r'"[^"]*"|\[[^\]]*\]'), '').toLowerCase();
    return RegExp('[dmy]').hasMatch(c) && !c.contains('0');
  }

  static String _fmtDate(double serial) {
    final d = DateTime.utc(1899, 12, 30).add(Duration(milliseconds: (serial * 86400000).round()));
    String two(int v) => v.toString().padLeft(2, '0');
    final hasTime = serial % 1 != 0;
    final date = '${two(d.day)}/${two(d.month)}/${d.year}';
    return hasTime ? '$date ${two(d.hour)}:${two(d.minute)}' : date;
  }

  static String _fmtNumber(String v, int fmt, Map<int, String> fmts) {
    final n = double.tryParse(v);
    if (n == null) return v;
    final code = fmts[fmt] ?? '';
    if (fmt == 9 || fmt == 10 || code.contains('%')) {
      final dec = fmt == 10 ? 2 : (code.contains('.') ? code.split('.').last.replaceAll(RegExp(r'[^0]'), '').length : 0);
      return '${(n * 100).toStringAsFixed(dec)}%';
    }
    if (fmt == 2 || fmt == 4 || RegExp(r'0\.0+').hasMatch(code)) {
      final dec = fmt == 2 || fmt == 4 ? 2 : RegExp(r'0\.(0+)').firstMatch(code)!.group(1)!.length;
      return n.toStringAsFixed(dec);
    }
    if (n == n.roundToDouble() && n.abs() < 1e15) return n.toInt().toString();
    var s = n.toStringAsPrecision(12);
    if (s.contains('.') && !s.contains('e')) s = s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
    return s;
  }

  void _loadSheet(XlsxSheet sheet) {
    sheet.loaded = true;
    final part = sheet.partPath;
    if (part == null) return;
    final doc = pkg.xml(part);
    if (doc == null) return;
    for (final c in desc(doc.rootElement, 'col')) {
      final min = attrInt(c, 'min'), max = attrInt(c, 'max');
      final w = double.tryParse(attr(c, 'width') ?? '');
      if (min == null || max == null || w == null) continue;
      for (var i = min; i <= max && i < min + 200; i++) {
        sheet.colWidths[i - 1] = w;
      }
    }
    final data = desc(doc.rootElement, 'sheetData').firstOrNull;
    var rowIndex = -1;
    for (final row in kids(data, 'row')) {
      rowIndex = (attrInt(row, 'r') ?? (rowIndex + 2)) - 1;
      var colIndex = -1;
      for (final c in kids(row, 'c')) {
        final ref = attr(c, 'r');
        final pos = ref != null ? parseRef(ref) : null;
        colIndex = pos?.$2 ?? colIndex + 1;
        final r = pos?.$1 ?? rowIndex;
        final type = attr(c, 't');
        final v = kid(c, 'v')?.innerText;
        final xf = (attrInt(c, 's') ?? 0) < _xfs.length ? _xfs[attrInt(c, 's') ?? 0] : null;
        final font = xf != null && xf.fontId < _fonts.length ? _fonts[xf.fontId] : null;
        var bijoy = font != null && _fontIsBijoy(font.name);
        String text;
        var number = false;
        switch (type) {
          case 's':
            final i = int.tryParse(v ?? '') ?? -1;
            text = i >= 0 && i < _shared.length ? _shared[i] : '';
            if (i >= 0 && i < _sharedBijoy.length && _sharedBijoy[i]) bijoy = true;
          case 'inlineStr':
            text = desc(c, 't').map((e) => e.innerText).join();
          case 'str':
            text = v ?? '';
          case 'b':
            text = v == '1' ? 'TRUE' : 'FALSE';
          case 'e':
            text = v ?? '#ERROR';
          default:
            if (v == null) continue;
            number = true;
            final fmt = xf?.numFmt ?? 0;
            final n = double.tryParse(v);
            text = n != null && _isDateFmt(fmt) ? _fmtDate(n) : _fmtNumber(v, fmt, _numFmts);
        }
        if (text.isEmpty) continue;
        if (bijoy) text = bijoyToUnicode(text);
        final fill = xf != null && xf.fillId < _fills.length ? _fills[xf.fillId] : null;
        sheet.rows.putIfAbsent(r, () => {})[colIndex] = XlsxCell(
          text,
          bold: font?.bold ?? false,
          color: font?.color,
          fill: fill,
          alignRight: number || (xf?.alignRight ?? false),
        );
        if (r + 1 > sheet.maxRow) sheet.maxRow = r + 1;
        if (colIndex + 1 > sheet.maxCol) sheet.maxCol = colIndex + 1;
      }
    }
  }
}
