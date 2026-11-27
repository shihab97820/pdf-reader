import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import '../services/bijoy.dart';
import 'docx.dart' show highlightSpans;
import 'ooxml.dart';

// ------------------------------------------------------------------ model

class PRun {
  PRun(this.text, {this.size = 18, this.bold = false, this.italic = false, this.underline = false, this.color});
  final String text;
  final double size; // pt
  final bool bold, italic, underline;
  final Color? color;
}

class PPara {
  PPara(this.runs, {this.align = TextAlign.left, this.bullet});
  final List<PRun> runs;
  final TextAlign align;
  final String? bullet;
}

sealed class PShape {
  PShape(this.rect);
  Rect rect; // EMU
}

class PTextShape extends PShape {
  PTextShape(super.rect, this.paras, {this.fill, this.border, this.anchor = 0, this.insets = const EdgeInsets.all(91440)});
  final List<PPara> paras;
  final Color? fill;
  final Color? border;
  final int anchor; // 0 top, 1 middle, 2 bottom
  final EdgeInsets insets; // EMU
}

class PImageShape extends PShape {
  PImageShape(super.rect, this.bytes);
  final Uint8List bytes;
}

class PTableShape extends PShape {
  PTableShape(super.rect, this.rows);
  final List<List<List<PPara>>> rows;
}

class PSlide {
  PSlide(this.shapes, {this.background, this.backgroundImage});
  final List<PShape> shapes;
  final Color? background;
  final Uint8List? backgroundImage;

  String get plainText {
    final b = StringBuffer();
    void paras(List<PPara> ps) {
      for (final p in ps) {
        b.writeln(p.runs.map((r) => r.text).join());
      }
    }

    for (final s in shapes) {
      if (s is PTextShape) paras(s.paras);
      if (s is PTableShape) {
        for (final r in s.rows) {
          for (final c in r) {
            paras(c);
          }
        }
      }
    }
    return b.toString();
  }
}

class PptxDocument {
  PptxDocument(this.slides, this.width, this.height);
  final List<PSlide> slides;
  final double width, height; // EMU
}

// ------------------------------------------------------------------ parser

class _Ph {
  _Ph(this.rect, this.size, this.anchor);
  final Rect? rect;
  final double? size;
  final int? anchor;
}

class PptxParser {
  PptxParser(this.pkg);
  final OoxmlPackage pkg;
  final Map<String, Color> _theme = {};

  static Future<PptxDocument> load(String path) async {
    final pkg = await OoxmlPackage.open(path);
    return PptxParser(pkg)._parse();
  }

  PptxDocument _parse() {
    final pres = pkg.xml('ppt/presentation.xml');
    if (pres == null) throw const FormatException('Not a PowerPoint file');
    final rels = pkg.rels('ppt/presentation.xml');
    final sz = desc(pres.rootElement, 'sldSz').firstOrNull;
    final w = (attrInt(sz, 'cx') ?? 9144000).toDouble();
    final h = (attrInt(sz, 'cy') ?? 6858000).toDouble();
    for (final t in rels.values) {
      if (t.contains('theme/')) {
        _loadTheme(t);
        break;
      }
    }
    final slides = <PSlide>[];
    for (final id in desc(pres.rootElement, 'sldId')) {
      final rid = attr(id, 'id') == null ? null : id.attributes.where((a) => a.name.local == 'id' && a.name.prefix == 'r').map((a) => a.value).firstOrNull;
      final target = rels[rid ?? ''];
      if (target == null) continue;
      try {
        slides.add(_slide(target));
      } catch (_) {
        slides.add(PSlide([
          PTextShape(Rect.fromLTWH(0, h / 3, w, h / 3), [
            PPara([PRun('This slide could not be shown.', size: 20)], align: TextAlign.center),
          ]),
        ]));
      }
    }
    return PptxDocument(slides, w, h);
  }

  void _loadTheme(String part) {
    final t = pkg.xml(part);
    final scheme = desc(t?.rootElement, 'clrScheme').firstOrNull;
    if (scheme == null) return;
    for (final c in scheme.childElements) {
      final srgb = attr(kid(c, 'srgbClr'), 'val') ?? attr(kid(c, 'sysClr'), 'lastClr');
      final n = int.tryParse(srgb ?? '', radix: 16);
      if (n != null) _theme[c.name.local] = Color(0xFF000000 | n);
    }
  }

  Color? _color(XmlElement? fillParent) {
    final solid = kid(fillParent, 'solidFill') ?? (fillParent?.name.local == 'solidFill' ? fillParent : null);
    if (solid == null) return null;
    final srgb = kid(solid, 'srgbClr');
    if (srgb != null) {
      final n = int.tryParse(attr(srgb, 'val') ?? '', radix: 16);
      return n == null ? null : Color(0xFF000000 | n);
    }
    final scheme = kid(solid, 'schemeClr');
    if (scheme != null) {
      var v = attr(scheme, 'val') ?? '';
      v = switch (v) { 'tx1' => 'dk1', 'bg1' => 'lt1', 'tx2' => 'dk2', 'bg2' => 'lt2', _ => v };
      return _theme[v];
    }
    final sys = kid(solid, 'sysClr');
    if (sys != null) {
      final n = int.tryParse(attr(sys, 'lastClr') ?? '', radix: 16);
      return n == null ? null : Color(0xFF000000 | n);
    }
    return null;
  }

  Rect? _xfrm(XmlElement? xfrm) {
    if (xfrm == null) return null;
    final off = kid(xfrm, 'off'), ext = kid(xfrm, 'ext');
    if (off == null || ext == null) return null;
    return Rect.fromLTWH(
      (attrInt(off, 'x') ?? 0).toDouble(),
      (attrInt(off, 'y') ?? 0).toDouble(),
      (attrInt(ext, 'cx') ?? 0).toDouble(),
      (attrInt(ext, 'cy') ?? 0).toDouble(),
    );
  }

  /// Placeholders of a layout/master: key "type:idx" and "type" -> geometry.
  Map<String, _Ph> _placeholders(String? part) {
    final out = <String, _Ph>{};
    if (part == null) return out;
    final doc = pkg.xml(part);
    if (doc == null) return out;
    for (final sp in desc(doc.rootElement, 'sp')) {
      final ph = desc(kid(sp, 'nvSpPr'), 'ph').firstOrNull;
      if (ph == null) continue;
      final type = attr(ph, 'type') ?? 'body';
      final idx = attr(ph, 'idx');
      final rect = _xfrm(path(sp, ['spPr', 'xfrm']));
      final defRpr = desc(kid(sp, 'txBody'), 'defRPr').firstOrNull ?? desc(sp, 'lvl1pPr').map((e) => kid(e, 'defRPr')).firstOrNull;
      final size = attrInt(defRpr, 'sz');
      final anchor = switch (attr(kid(kid(sp, 'txBody'), 'bodyPr'), 'anchor')) { 'ctr' => 1, 'b' => 2, 't' => 0, _ => null };
      final info = _Ph(rect, size != null ? size / 100 : null, anchor);
      if (idx != null) out['$type:$idx'] = info;
      out.putIfAbsent(type, () => info);
      if (idx != null) out.putIfAbsent('idx:$idx', () => info);
    }
    return out;
  }

  PSlide _slide(String part) {
    final doc = pkg.xml(part)!;
    final rels = pkg.rels(part);
    final layoutPart = rels.values.where((t) => t.contains('slideLayouts/')).firstOrNull;
    final masterPart = layoutPart == null ? null : pkg.rels(layoutPart).values.where((t) => t.contains('slideMasters/')).firstOrNull;
    final layoutPh = _placeholders(layoutPart);
    final masterPh = _placeholders(masterPart);

    _Ph? lookup(String type, String? idx) {
      for (final m in [layoutPh, masterPh]) {
        final r = (idx != null ? m['$type:$idx'] ?? m['idx:$idx'] : null) ?? m[type] ?? (type == 'ctrTitle' ? m['title'] : null) ?? (type == 'subTitle' ? m['body'] : null);
        if (r != null && r.rect != null) return r;
      }
      return null;
    }

    // Background (slide, then layout, then master)
    Color? bg;
    Uint8List? bgImg;
    for (final (pt, rr) in [(part, rels), if (layoutPart != null) (layoutPart, pkg.rels(layoutPart)), if (masterPart != null) (masterPart, pkg.rels(masterPart))]) {
      final d = pt == part ? doc : pkg.xml(pt);
      final bgPr = path(d?.rootElement, ['cSld', 'bg', 'bgPr']);
      if (bgPr == null) continue;
      bg = _color(bgPr);
      final blip = desc(kid(bgPr, 'blipFill'), 'blip').firstOrNull;
      final id = attr(blip, 'embed');
      if (id != null && rr[id] != null) bgImg = pkg.bytes(rr[id]!);
      if (bg != null || bgImg != null) break;
    }

    final shapes = <PShape>[];
    final tree = path(doc.rootElement, ['cSld', 'spTree']);
    _shapes(tree, rels, shapes, lookup, (r) => r);
    return PSlide(shapes, background: bg ?? Colors.white, backgroundImage: bgImg);
  }

  void _shapes(
    XmlElement? tree,
    Map<String, String> rels,
    List<PShape> out,
    _Ph? Function(String, String?) lookup,
    Rect Function(Rect) tx,
  ) {
    if (tree == null) return;
    for (final e in tree.childElements) {
      switch (e.name.local) {
        case 'sp':
          final ph = desc(kid(e, 'nvSpPr'), 'ph').firstOrNull;
          final type = ph == null ? null : (attr(ph, 'type') ?? 'body');
          final phInfo = type == null ? null : lookup(type, attr(ph, 'idx'));
          final rect = _xfrm(path(e, ['spPr', 'xfrm'])) ?? phInfo?.rect;
          if (rect == null) continue;
          final defSize = phInfo?.size ?? (type == 'title' || type == 'ctrTitle' ? 40.0 : 18.0);
          final body = kid(e, 'txBody');
          final paras = _paras(body, defSize);
          final spPr = kid(e, 'spPr');
          final fill = _color(spPr);
          final line = _color(kid(spPr, 'ln'));
          final bodyPr = kid(body, 'bodyPr');
          final anchor = switch (attr(bodyPr, 'anchor')) { 'ctr' => 1, 'b' => 2, 't' => 0, _ => phInfo?.anchor ?? (type == 'ctrTitle' || type == 'title' ? 1 : 0) };
          final ins = EdgeInsets.fromLTRB(
            (attrInt(bodyPr, 'lIns') ?? 91440).toDouble(),
            (attrInt(bodyPr, 'tIns') ?? 45720).toDouble(),
            (attrInt(bodyPr, 'rIns') ?? 91440).toDouble(),
            (attrInt(bodyPr, 'bIns') ?? 45720).toDouble(),
          );
          if (paras.every((p) => p.runs.every((r) => r.text.trim().isEmpty)) && fill == null && line == null) continue;
          out.add(PTextShape(tx(rect), paras, fill: fill, border: line, anchor: anchor, insets: ins));
        case 'pic':
          final rect = _xfrm(path(e, ['spPr', 'xfrm']));
          final blip = desc(kid(e, 'blipFill'), 'blip').firstOrNull;
          final id = attr(blip, 'embed');
          if (rect == null || id == null) continue;
          final target = rels[id];
          if (target == null) continue;
          final ext = p.extension(target).toLowerCase();
          if (ext == '.emf' || ext == '.wmf') continue; // not supported by Flutter
          final bytes = pkg.bytes(target);
          if (bytes != null) out.add(PImageShape(tx(rect), bytes));
        case 'grpSp':
          final x = path(e, ['grpSpPr', 'xfrm']);
          final rect = _xfrm(x);
          final chOff = kid(x, 'chOff'), chExt = kid(x, 'chExt');
          if (rect == null || chOff == null || chExt == null) {
            _shapes(e, rels, out, lookup, tx);
            continue;
          }
          final cx = (attrInt(chOff, 'x') ?? 0).toDouble(), cy = (attrInt(chOff, 'y') ?? 0).toDouble();
          final cw = (attrInt(chExt, 'cx') ?? 1).toDouble(), chh = (attrInt(chExt, 'cy') ?? 1).toDouble();
          final sx = cw == 0 ? 1.0 : rect.width / cw, sy = chh == 0 ? 1.0 : rect.height / chh;
          _shapes(e, rels, out, lookup, (r) => tx(Rect.fromLTWH(rect.left + (r.left - cx) * sx, rect.top + (r.top - cy) * sy, r.width * sx, r.height * sy)));
        case 'graphicFrame':
          final rect = _xfrm(kid(e, 'xfrm'));
          final tbl = desc(e, 'tbl').firstOrNull;
          if (rect == null || tbl == null) continue;
          final rows = <List<List<PPara>>>[];
          for (final tr in kids(tbl, 'tr')) {
            rows.add([for (final tc in kids(tr, 'tc')) _paras(kid(tc, 'txBody'), 14)]);
          }
          out.add(PTableShape(tx(rect), rows));
      }
    }
  }

  List<PPara> _paras(XmlElement? body, double defSize) {
    final out = <PPara>[];
    if (body == null) return out;
    final lst = kid(body, 'lstStyle');
    final lstSize = attrInt(desc(lst, 'defRPr').firstOrNull, 'sz');
    final base = lstSize != null ? lstSize / 100 : defSize;
    final autofit = desc(kid(body, 'bodyPr'), 'normAutofit').firstOrNull;
    final scale = (attrInt(autofit, 'fontScale') ?? 100000) / 100000;
    for (final pEl in kids(body, 'p')) {
      final pPr = kid(pEl, 'pPr');
      final align = switch (attr(pPr, 'algn')) { 'ctr' => TextAlign.center, 'r' => TextAlign.right, 'just' => TextAlign.justify, _ => TextAlign.left };
      final bu = attr(kid(pPr, 'buChar'), 'char');
      final runs = <PRun>[];
      final endSize = attrInt(kid(pEl, 'endParaRPr'), 'sz');
      for (final r in pEl.childElements) {
        if (r.name.local == 'br') {
          runs.add(PRun('\n', size: base * scale));
          continue;
        }
        if (r.name.local != 'r' && r.name.local != 'fld') continue;
        final rPr = kid(r, 'rPr');
        final sz = attrInt(rPr, 'sz');
        final font = attr(kid(rPr, 'latin'), 'typeface') ?? '';
        var text = kid(r, 't')?.innerText ?? '';
        if (font.toUpperCase().contains('MJ') || font.toLowerCase().contains('sutonny')) text = bijoyToUnicode(text);
        runs.add(PRun(
          text,
          size: (sz != null ? sz / 100 : (endSize != null ? endSize / 100 : base)) * scale,
          bold: attr(rPr, 'b') == '1',
          italic: attr(rPr, 'i') == '1',
          underline: (attr(rPr, 'u') ?? 'none') != 'none',
          color: _color(rPr),
        ));
      }
      out.add(PPara(runs, align: align, bullet: bu));
    }
    return out;
  }
}

// ------------------------------------------------------------------ view

/// Draws one slide at the given pixel width.
class SlideView extends StatelessWidget {
  const SlideView({super.key, required this.doc, required this.slide, required this.width, this.query = ''});
  final PptxDocument doc;
  final PSlide slide;
  final double width;
  final String query;

  @override
  Widget build(BuildContext context) {
    final k = width / doc.width; // px per EMU
    final height = doc.height * k;
    final q = query.trim().toLowerCase();
    Rect r(Rect e) => Rect.fromLTWH(e.left * k, e.top * k, e.width * k, e.height * k);
    double fs(double pt) => pt * emuPerPt * k;

    List<Widget> paraWidgets(List<PPara> ps, {double? sizeOverride}) => [
      for (final para in ps)
        Text.rich(
          TextSpan(children: [
            if (para.bullet != null && para.runs.isNotEmpty) TextSpan(text: '${para.bullet} ', style: TextStyle(fontSize: fs(para.runs.first.size), color: Colors.black)),
            for (final run in para.runs)
              ...highlightSpans(
                run.text,
                q,
                TextStyle(
                  fontSize: fs(sizeOverride ?? run.size),
                  fontWeight: run.bold ? FontWeight.bold : FontWeight.normal,
                  fontStyle: run.italic ? FontStyle.italic : FontStyle.normal,
                  decoration: run.underline ? TextDecoration.underline : null,
                  color: run.color ?? Colors.black,
                  height: 1.15,
                ),
              ),
            if (para.runs.isEmpty) TextSpan(text: ' ', style: TextStyle(fontSize: fs(12))),
          ]),
          textAlign: para.align,
        ),
    ];

    return ClipRect(
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: slide.background ?? Colors.white,
          image: slide.backgroundImage == null ? null : DecorationImage(image: MemoryImage(slide.backgroundImage!), fit: BoxFit.cover),
        ),
        child: Stack(
          children: [
            for (final s in slide.shapes)
              Positioned.fromRect(
                rect: r(s.rect),
                child: switch (s) {
                  final PImageShape img => Image.memory(img.bytes, fit: BoxFit.fill, errorBuilder: (_, _, _) => const SizedBox()),
                  final PTextShape t => Container(
                    decoration: BoxDecoration(
                      color: t.fill,
                      border: t.border == null ? null : Border.all(color: t.border!, width: 1),
                    ),
                    padding: EdgeInsets.fromLTRB(t.insets.left * k, t.insets.top * k, t.insets.right * k, t.insets.bottom * k),
                    child: OverflowBox(
                      alignment: switch (t.anchor) { 1 => Alignment.center, 2 => Alignment.bottomCenter, _ => Alignment.topCenter },
                      maxHeight: double.infinity,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: paraWidgets(t.paras),
                      ),
                    ),
                  ),
                  final PTableShape tb => SingleChildScrollView(
                    physics: const NeverScrollableScrollPhysics(),
                    child: Table(
                      border: TableBorder.all(color: Colors.black45, width: 0.8),
                      children: [
                        for (final row in _norm(tb.rows))
                          TableRow(children: [
                            for (final cell in row)
                              Padding(
                                padding: EdgeInsets.all(4 * k * emuPerPt),
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: paraWidgets(cell)),
                              ),
                          ]),
                      ],
                    ),
                  ),
                },
              ),
          ],
        ),
      ),
    );
  }

  static List<List<List<PPara>>> _norm(List<List<List<PPara>>> rows) {
    var maxC = 0;
    for (final r in rows) {
      if (r.length > maxC) maxC = r.length;
    }
    return [
      for (final r in rows)
        if (maxC > 0) [...r, for (var i = r.length; i < maxC; i++) <PPara>[]],
    ];
  }
}
