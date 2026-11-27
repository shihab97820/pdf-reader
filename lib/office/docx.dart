import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:xml/xml.dart';

import '../services/bijoy.dart';
import 'ooxml.dart';

// ------------------------------------------------------------------ model

sealed class DocBlock {}

class DocRun {
  DocRun({this.text = '', this.bold = false, this.italic = false, this.underline = false, this.strike = false, this.size, this.color, this.highlight, this.image, this.imageW, this.imageH});
  String text;
  bool bold, italic, underline, strike;
  double? size; // pt
  Color? color;
  Color? highlight;
  Uint8List? image;
  double? imageW, imageH; // pt
}

class DocPara extends DocBlock {
  DocPara(this.runs, {this.align = TextAlign.left, this.headingLevel = 0, this.bullet, this.indentPt = 0, this.spaceAfterPt = 6, this.pageBreakBefore = false});
  final List<DocRun> runs;
  final TextAlign align;
  final int headingLevel;
  final String? bullet;
  final double indentPt;
  final double spaceAfterPt;
  final bool pageBreakBefore;
  String get plainText => runs.map((r) => r.text).join();
}

class DocTable extends DocBlock {
  DocTable(this.rows);
  final List<List<List<DocBlock>>> rows; // row -> cell -> blocks
}

class DocxDocument {
  DocxDocument(this.blocks);
  final List<DocBlock> blocks;

  /// Every paragraph in reading order (including those inside tables), for search.
  List<DocPara> get allParagraphs {
    final out = <DocPara>[];
    void walk(List<DocBlock> bs) {
      for (final b in bs) {
        if (b is DocPara) out.add(b);
        if (b is DocTable) {
          for (final r in b.rows) {
            for (final c in r) {
              walk(c);
            }
          }
        }
      }
    }

    walk(blocks);
    return out;
  }
}

// ------------------------------------------------------------------ parser

Color? _hex(String? v) {
  if (v == null || v == 'auto' || v.length < 6) return null;
  final n = int.tryParse(v.substring(0, 6), radix: 16);
  return n == null ? null : Color(0xFF000000 | n);
}

const _highlightColors = {
  'yellow': Color(0xFFFFFF00),
  'green': Color(0xFF00FF00),
  'cyan': Color(0xFF00FFFF),
  'magenta': Color(0xFFFF00FF),
  'blue': Color(0xFF0000FF),
  'red': Color(0xFFFF0000),
  'lightGray': Color(0xFFD3D3D3),
  'darkGray': Color(0xFFA9A9A9),
};

class _StyleInfo {
  double? size;
  bool? bold;
  bool? italic;
  Color? color;
  String? font;
  int heading = 0;
  String? basedOn;
}

class DocxParser {
  DocxParser(this.pkg);
  final OoxmlPackage pkg;
  late final Map<String, String> _rels;
  final Map<String, _StyleInfo> _styles = {};
  double _defaultSize = 11;
  String? _defaultFont;

  static Future<DocxDocument> load(String path) async {
    final pkg = await OoxmlPackage.open(path);
    return DocxParser(pkg)._parse();
  }

  DocxDocument _parse() {
    final doc = pkg.xml('word/document.xml');
    if (doc == null) throw const FormatException('Not a Word document');
    _rels = pkg.rels('word/document.xml');
    _loadStyles();
    final body = desc(doc.rootElement, 'body').firstOrNull;
    return DocxDocument(_blocks(body));
  }

  void _loadStyles() {
    final st = pkg.xml('word/styles.xml');
    if (st == null) return;
    final rprDefault = path(st.rootElement, ['docDefaults', 'rPrDefault', 'rPr']);
    final sz = attrInt(kid(rprDefault, 'sz'), 'val');
    if (sz != null) _defaultSize = sz / 2;
    _defaultFont = attr(kid(rprDefault, 'rFonts'), 'ascii');
    for (final s in kids(st.rootElement, 'style')) {
      final id = attr(s, 'styleId');
      if (id == null) continue;
      final info = _StyleInfo();
      final name = (attr(kid(s, 'name'), 'val') ?? '').toLowerCase();
      final m = RegExp(r'heading\s*(\d)').firstMatch(name);
      if (m != null) info.heading = int.parse(m.group(1)!);
      if (name == 'title') info.heading = 1;
      info.basedOn = attr(kid(s, 'basedOn'), 'val');
      final rpr = kid(s, 'rPr');
      if (rpr != null) {
        final ssz = attrInt(kid(rpr, 'sz'), 'val');
        if (ssz != null) info.size = ssz / 2;
        if (kid(rpr, 'b') != null) info.bold = flagOn(kid(rpr, 'b'));
        if (kid(rpr, 'i') != null) info.italic = flagOn(kid(rpr, 'i'));
        info.color = _hex(attr(kid(rpr, 'color'), 'val'));
        info.font = attr(kid(rpr, 'rFonts'), 'ascii');
      }
      final ppr = kid(s, 'pPr');
      final ol = attrInt(kid(ppr, 'outlineLvl'), 'val');
      if (ol != null && info.heading == 0) info.heading = ol + 1;
      _styles[id] = info;
    }
  }

  _StyleInfo _resolve(String? id) {
    final out = _StyleInfo();
    var cur = id;
    var guard = 0;
    while (cur != null && guard++ < 10) {
      final s = _styles[cur];
      if (s == null) break;
      out.size ??= s.size;
      out.bold ??= s.bold;
      out.italic ??= s.italic;
      out.color ??= s.color;
      out.font ??= s.font;
      if (out.heading == 0) out.heading = s.heading;
      cur = s.basedOn;
    }
    return out;
  }

  List<DocBlock> _blocks(XmlElement? container) {
    final out = <DocBlock>[];
    if (container == null) return out;
    for (final e in container.childElements) {
      switch (e.name.local) {
        case 'p':
          out.add(_para(e));
        case 'tbl':
          out.add(_table(e));
        case 'sdt':
          out.addAll(_blocks(kid(e, 'sdtContent')));
        case 'customXml':
          out.addAll(_blocks(e));
      }
    }
    return out;
  }

  DocTable _table(XmlElement tbl) {
    final rows = <List<List<DocBlock>>>[];
    for (final tr in kids(tbl, 'tr')) {
      final cells = <List<DocBlock>>[];
      for (final tc in kids(tr, 'tc')) {
        cells.add(_blocks(tc));
      }
      rows.add(cells);
    }
    return DocTable(rows);
  }

  DocPara _para(XmlElement p) {
    final ppr = kid(p, 'pPr');
    final styleId = attr(kid(ppr, 'pStyle'), 'val');
    final style = _resolve(styleId);
    final jc = attr(kid(ppr, 'jc'), 'val');
    final align = switch (jc) {
      'center' => TextAlign.center,
      'right' || 'end' => TextAlign.right,
      'both' || 'distribute' => TextAlign.justify,
      _ => TextAlign.left,
    };
    String? bullet;
    final numPr = kid(ppr, 'numPr');
    if (numPr != null) {
      final lvl = attrInt(kid(numPr, 'ilvl'), 'val') ?? 0;
      bullet = lvl.isEven ? '•' : '◦';
    }
    final ind = kid(ppr, 'ind');
    final indent = ((attrInt(ind, 'left') ?? attrInt(ind, 'start') ?? 0) / 20).toDouble();
    final after = attrInt(kid(ppr, 'spacing'), 'after');
    final runs = <DocRun>[];
    var pageBreak = kid(ppr, 'pageBreakBefore') != null;

    void addRuns(XmlElement parent) {
      for (final c in parent.childElements) {
        switch (c.name.local) {
          case 'r':
            final r = _run(c, style);
            if (r == null) {
              pageBreak = true;
            } else {
              runs.addAll(r);
            }
          case 'hyperlink' || 'smartTag' || 'ins' || 'fldSimple' || 'customXml':
            addRuns(c);
          case 'sdt':
            final content = kid(c, 'sdtContent');
            if (content != null) addRuns(content);
        }
      }
    }

    addRuns(p);
    return DocPara(
      runs,
      align: align,
      headingLevel: style.heading,
      bullet: bullet,
      indentPt: indent,
      spaceAfterPt: after != null ? after / 20 : 6,
      pageBreakBefore: pageBreak,
    );
  }

  /// Returns null for a lone page break.
  List<DocRun>? _run(XmlElement r, _StyleInfo pStyle) {
    final rpr = kid(r, 'rPr');
    final cStyle = _resolve(attr(kid(rpr, 'rStyle'), 'val'));
    final szV = attrInt(kid(rpr, 'sz'), 'val');
    final size = szV != null ? szV / 2 : (cStyle.size ?? pStyle.size ?? _defaultSize);
    final bold = kid(rpr, 'b') != null ? flagOn(kid(rpr, 'b')) : (cStyle.bold ?? pStyle.bold ?? false);
    final italic = kid(rpr, 'i') != null ? flagOn(kid(rpr, 'i')) : (cStyle.italic ?? pStyle.italic ?? false);
    final u = kid(rpr, 'u');
    final underline = u != null && attr(u, 'val') != 'none';
    final strike = flagOn(kid(rpr, 'strike'));
    final color = _hex(attr(kid(rpr, 'color'), 'val')) ?? cStyle.color ?? pStyle.color;
    final hl = _highlightColors[attr(kid(rpr, 'highlight'), 'val')] ?? _hex(attr(kid(rpr, 'shd'), 'fill'));
    final fonts = kid(rpr, 'rFonts');
    final font = attr(fonts, 'ascii') ?? attr(fonts, 'hAnsi') ?? cStyle.font ?? pStyle.font ?? _defaultFont ?? '';
    final bijoy = font.toUpperCase().contains('MJ') || font.toLowerCase().contains('sutonny');

    DocRun mk(String text) => DocRun(
      text: bijoy ? bijoyToUnicode(text) : text,
      bold: bold,
      italic: italic,
      underline: underline,
      strike: strike,
      size: size,
      color: color,
      highlight: hl,
    );

    final out = <DocRun>[];
    var onlyBreak = true;
    for (final c in r.childElements) {
      switch (c.name.local) {
        case 't':
          out.add(mk(c.innerText));
          onlyBreak = false;
        case 'tab':
          out.add(mk('\t'));
          onlyBreak = false;
        case 'br' || 'cr':
          if (attr(c, 'type') != 'page') {
            out.add(mk('\n'));
            onlyBreak = false;
          }
        case 'noBreakHyphen':
          out.add(mk('-'));
          onlyBreak = false;
        case 'drawing' || 'pict':
          final img = _image(c);
          if (img != null) {
            out.add(img);
            onlyBreak = false;
          }
        case 'rPr':
          break;
        default:
          break;
      }
    }
    final hasPageBreak = desc(r, 'br').any((b) => attr(b, 'type') == 'page');
    if (out.isEmpty && hasPageBreak && onlyBreak) return null;
    return out;
  }

  DocRun? _image(XmlElement drawing) {
    final blip = desc(drawing, 'blip').firstOrNull;
    final id = attr(blip, 'embed') ?? attr(desc(drawing, 'imagedata').firstOrNull, 'id');
    if (id == null) return null;
    final target = _rels[id];
    if (target == null) return null;
    final bytes = pkg.bytes(target);
    if (bytes == null) return null;
    final ext = desc(drawing, 'extent').firstOrNull;
    final cx = attrInt(ext, 'cx'), cy = attrInt(ext, 'cy');
    return DocRun(
      image: bytes,
      imageW: cx != null ? cx / emuPerPt : null,
      imageH: cy != null ? cy / emuPerPt : null,
    );
  }
}

// ------------------------------------------------------------------ view

const docxPageWidthPt = 595.0; // A4
const _ptToPx = 1.333;

/// Renders a Word document as a white page; [query] matches are highlighted.
class DocxView extends StatelessWidget {
  const DocxView({super.key, required this.doc, required this.zoom, this.query = '', this.paraKeys, this.currentMatchPara});
  final DocxDocument doc;
  final double zoom;
  final String query;
  final Map<DocPara, GlobalKey>? paraKeys;
  final DocPara? currentMatchPara;

  @override
  Widget build(BuildContext context) {
    final scale = zoom * _ptToPx;
    return Container(
      width: docxPageWidthPt * scale,
      color: Colors.white,
      padding: EdgeInsets.symmetric(horizontal: 56 * scale, vertical: 56 * scale),
      child: DefaultTextStyle(
        style: TextStyle(color: Colors.black, fontSize: 11 * scale, height: 1.25),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [for (final b in doc.blocks) _block(b, scale)],
        ),
      ),
    );
  }

  Widget _block(DocBlock b, double scale) {
    switch (b) {
      case final DocPara para:
        return _para(para, scale);
      case final DocTable table:
        return Padding(
          padding: EdgeInsets.only(bottom: 6 * scale),
          child: Table(
            border: TableBorder.all(color: Colors.black54, width: 0.6),
            defaultVerticalAlignment: TableCellVerticalAlignment.top,
            children: [
              for (final row in _normalizeRows(table.rows))
                TableRow(
                  children: [
                    for (final cell in row)
                      Padding(
                        padding: EdgeInsets.all(3 * scale),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [for (final cb in cell) _block(cb, scale)],
                        ),
                      ),
                  ],
                ),
            ],
          ),
        );
    }
  }

  static List<List<List<DocBlock>>> _normalizeRows(List<List<List<DocBlock>>> rows) {
    var maxCols = 0;
    for (final r in rows) {
      if (r.length > maxCols) maxCols = r.length;
    }
    return [
      for (final r in rows)
        if (maxCols > 0) [...r, for (var i = r.length; i < maxCols; i++) <DocBlock>[]],
    ];
  }

  Widget _para(DocPara p, double scale) {
    final spans = <InlineSpan>[];
    if (p.bullet != null) spans.add(TextSpan(text: '${p.bullet}  '));
    final q = query.trim().toLowerCase();
    for (final r in p.runs) {
      if (r.image != null) {
        final w = (r.imageW ?? 200) * scale, h = (r.imageH ?? 150) * scale;
        spans.add(WidgetSpan(child: Image.memory(r.image!, width: w, height: h, fit: BoxFit.contain, errorBuilder: (_, _, _) => SizedBox(width: w, height: h))));
        continue;
      }
      final headingScale = switch (p.headingLevel) { 1 => 1.6, 2 => 1.35, 3 => 1.2, _ => 1.0 };
      final style = TextStyle(
        fontSize: (r.size ?? 11) * scale * (p.headingLevel > 0 && (r.size ?? 11) <= 12 ? headingScale : 1.0),
        fontWeight: r.bold || p.headingLevel > 0 ? FontWeight.bold : FontWeight.normal,
        fontStyle: r.italic ? FontStyle.italic : FontStyle.normal,
        decoration: TextDecoration.combine([
          if (r.underline) TextDecoration.underline,
          if (r.strike) TextDecoration.lineThrough,
        ]),
        color: r.color ?? Colors.black,
        backgroundColor: r.highlight,
      );
      spans.addAll(highlightSpans(r.text, q, style, current: identical(p, currentMatchPara)));
    }
    if (spans.isEmpty) spans.add(const TextSpan(text: ' '));
    return Padding(
      key: paraKeys?[p],
      padding: EdgeInsets.only(left: p.indentPt * scale, bottom: p.spaceAfterPt * scale, top: p.headingLevel > 0 ? 6 * scale : 0),
      child: Text.rich(TextSpan(children: spans), textAlign: p.align),
    );
  }
}

/// Splits [text] into spans with search matches highlighted.
List<InlineSpan> highlightSpans(String text, String lowerQuery, TextStyle style, {bool current = false}) {
  if (lowerQuery.isEmpty) return [TextSpan(text: text, style: style)];
  final lower = text.toLowerCase();
  final out = <InlineSpan>[];
  var i = 0;
  while (true) {
    final j = lower.indexOf(lowerQuery, i);
    if (j < 0) break;
    if (j > i) out.add(TextSpan(text: text.substring(i, j), style: style));
    out.add(TextSpan(
      text: text.substring(j, j + lowerQuery.length),
      style: style.copyWith(backgroundColor: current ? const Color(0xFFFF9800) : const Color(0xFFFFEB3B)),
    ));
    i = j + lowerQuery.length;
  }
  if (i < text.length) out.add(TextSpan(text: text.substring(i), style: style));
  return out;
}
