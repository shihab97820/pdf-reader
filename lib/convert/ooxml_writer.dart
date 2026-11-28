import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// Tiny writers for .docx / .xlsx / .pptx files (enough for converted content).

String esc(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll(RegExp(r'[\u0000-\u0008\u000B\u000C\u000E-\u001F]'), '');

const _xmlHead = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n';
const _rel = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
const _pkgRel = 'http://schemas.openxmlformats.org/package/2006/relationships';
const _nsA = 'http://schemas.openxmlformats.org/drawingml/2006/main';
const _nsP = 'http://schemas.openxmlformats.org/presentationml/2006/main';

class _Zip {
  final _archive = Archive();
  void text(String name, String content) {
    final b = utf8.encode(content);
    _archive.addFile(ArchiveFile(name, b.length, b));
  }

  void bytes(String name, Uint8List b) => _archive.addFile(ArchiveFile(name, b.length, b));

  Uint8List build() => Uint8List.fromList(ZipEncoder().encode(_archive));
}

String _rels(List<(String id, String type, String target)> rels) {
  final b = StringBuffer('$_xmlHead<Relationships xmlns="$_pkgRel">');
  for (final (id, type, target) in rels) {
    b.write('<Relationship Id="$id" Type="$_rel/$type" Target="$target"/>');
  }
  b.write('</Relationships>');
  return b.toString();
}

/// An image to embed: encoded PNG/JPEG plus its pixel size.
class EmbedImage {
  EmbedImage(this.bytes, this.width, this.height, {this.ext = 'png'});
  final Uint8List bytes;
  final int width, height;
  final String ext; // png | jpeg
}

// ------------------------------------------------------------------ DOCX

sealed class DocxItem {}

class DocxText extends DocxItem {
  DocxText(this.text);
  final String text;
}

class DocxImage extends DocxItem {
  DocxImage(this.image);
  final EmbedImage image;
}

class DocxPageBreak extends DocxItem {}

Uint8List buildDocx(List<DocxItem> items) {
  final z = _Zip();
  final body = StringBuffer();
  final rels = <(String, String, String)>[];
  var imgNo = 0;
  const maxW = 5760000.0, maxH = 8640000.0; // 16 cm x 24 cm in EMU
  for (final it in items) {
    switch (it) {
      case DocxText(:final text):
        body.write('<w:p><w:r><w:rPr><w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:cs="Nirmala UI"/></w:rPr>'
            '<w:t xml:space="preserve">${esc(text)}</w:t></w:r></w:p>');
      case DocxPageBreak():
        body.write('<w:p><w:r><w:br w:type="page"/></w:r></w:p>');
      case DocxImage(:final image):
        imgNo++;
        final id = 'rIdImg$imgNo';
        final name = 'image$imgNo.${image.ext}';
        z.bytes('word/media/$name', image.bytes);
        rels.add((id, 'image', 'media/$name'));
        var w = maxW, h = maxW * image.height / image.width;
        if (h > maxH) {
          h = maxH;
          w = maxH * image.width / image.height;
        }
        final cx = w.round(), cy = h.round();
        body.write('<w:p><w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0">'
            '<wp:extent cx="$cx" cy="$cy"/><wp:docPr id="$imgNo" name="Picture $imgNo"/>'
            '<a:graphic xmlns:a="$_nsA"><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">'
            '<pic:pic xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture">'
            '<pic:nvPicPr><pic:cNvPr id="$imgNo" name="$name"/><pic:cNvPicPr/></pic:nvPicPr>'
            '<pic:blipFill><a:blip r:embed="$id"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>'
            '<pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="$cx" cy="$cy"/></a:xfrm>'
            '<a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic>'
            '</wp:inline></w:drawing></w:r></w:p>');
    }
  }
  z.text('[Content_Types].xml', '$_xmlHead<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Default Extension="png" ContentType="image/png"/>'
      '<Default Extension="jpeg" ContentType="image/jpeg"/>'
      '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
      '</Types>');
  z.text('_rels/.rels', _rels([('rId1', 'officeDocument', 'word/document.xml')]));
  z.text('word/_rels/document.xml.rels', _rels(rels));
  z.text('word/document.xml', '$_xmlHead<w:document '
      'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
      'xmlns:r="$_rel" '
      'xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" '
      'xmlns:a="$_nsA"><w:body>$body'
      '<w:sectPr><w:pgSz w:w="11906" w:h="16838"/>'
      '<w:pgMar w:top="1134" w:right="1134" w:bottom="1134" w:left="1134" w:header="0" w:footer="0" w:gutter="0"/>'
      '</w:sectPr></w:body></w:document>');
  return z.build();
}

// ------------------------------------------------------------------ XLSX

String _colName(int c) {
  var n = c + 1, s = '';
  while (n > 0) {
    final m = (n - 1) % 26;
    s = String.fromCharCode(65 + m) + s;
    n = (n - 1) ~/ 26;
  }
  return s;
}

/// [sheets]: name -> rows -> cells.
Uint8List buildXlsx(List<(String, List<List<String>>)> sheets) {
  final z = _Zip();
  final ct = StringBuffer('$_xmlHead<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>');
  final wbSheets = StringBuffer();
  final wbRels = <(String, String, String)>[];
  final numRe = RegExp(r'^-?\d+(\.\d+)?$');
  for (var i = 0; i < sheets.length; i++) {
    final (name, rows) = sheets[i];
    final n = i + 1;
    ct.write('<Override PartName="/xl/worksheets/sheet$n.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>');
    final safe = name.replaceAll(RegExp(r'[\[\]\*\?/\\:]'), ' ');
    wbSheets.write('<sheet name="${esc(safe.length > 31 ? safe.substring(0, 31) : safe)}" sheetId="$n" r:id="rId$n"/>');
    wbRels.add(('rId$n', 'worksheet', 'worksheets/sheet$n.xml'));
    final data = StringBuffer();
    for (var r = 0; r < rows.length; r++) {
      data.write('<row r="${r + 1}">');
      for (var c = 0; c < rows[r].length; c++) {
        final v = rows[r][c];
        if (v.isEmpty) continue;
        final ref = '${_colName(c)}${r + 1}';
        final plain = v.replaceAll(',', '');
        if (numRe.hasMatch(plain) && plain.length < 15) {
          data.write('<c r="$ref"><v>$plain</v></c>');
        } else {
          data.write('<c r="$ref" t="inlineStr"><is><t xml:space="preserve">${esc(v)}</t></is></c>');
        }
      }
      data.write('</row>');
    }
    z.text('xl/worksheets/sheet$n.xml', '$_xmlHead<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
        '<sheetData>$data</sheetData></worksheet>');
  }
  ct.write('</Types>');
  z.text('[Content_Types].xml', ct.toString());
  z.text('_rels/.rels', _rels([('rId1', 'officeDocument', 'xl/workbook.xml')]));
  z.text('xl/_rels/workbook.xml.rels', _rels(wbRels));
  z.text('xl/workbook.xml', '$_xmlHead<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="$_rel">'
      '<sheets>$wbSheets</sheets></workbook>');
  return z.build();
}

// ------------------------------------------------------------------ PPTX

const _emptyTree = '<p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>'
    '<p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr>';

String _theme() {
  String c(String name, String hex) => '<a:$name><a:srgbClr val="$hex"/></a:$name>';
  const solid = '<a:solidFill><a:schemeClr val="phClr"/></a:solidFill>';
  const ln = '<a:ln w="9525"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln>';
  const eff = '<a:effectStyle><a:effectLst/></a:effectStyle>';
  return '$_xmlHead<a:theme xmlns:a="$_nsA" name="Office Theme"><a:themeElements>'
      '<a:clrScheme name="Office">${c('dk1', '000000')}${c('lt1', 'FFFFFF')}${c('dk2', '44546A')}${c('lt2', 'E7E6E6')}'
      '${c('accent1', '4472C4')}${c('accent2', 'ED7D31')}${c('accent3', 'A5A5A5')}${c('accent4', 'FFC000')}'
      '${c('accent5', '5B9BD5')}${c('accent6', '70AD47')}${c('hlink', '0563C1')}${c('folHlink', '954F72')}</a:clrScheme>'
      '<a:fontScheme name="Office"><a:majorFont><a:latin typeface="Calibri"/><a:ea typeface=""/><a:cs typeface=""/></a:majorFont>'
      '<a:minorFont><a:latin typeface="Calibri"/><a:ea typeface=""/><a:cs typeface=""/></a:minorFont></a:fontScheme>'
      '<a:fmtScheme name="Office"><a:fillStyleLst>$solid$solid$solid</a:fillStyleLst>'
      '<a:lnStyleLst>$ln$ln$ln</a:lnStyleLst><a:effectStyleLst>$eff$eff$eff</a:effectStyleLst>'
      '<a:bgFillStyleLst>$solid$solid$solid</a:bgFillStyleLst></a:fmtScheme>'
      '</a:themeElements><a:objectDefaults/><a:extraClrSchemeLst/></a:theme>';
}

/// One picture per slide, filling the slide. Slide size follows the first image (max 13.33 in wide).
Uint8List buildPptx(List<EmbedImage> slides) {
  final z = _Zip();
  final first = slides.first;
  const slideW = 12192000; // 13.33 in
  final slideH = (slideW * first.height / first.width).round().clamp(914400, 51206400);
  final ct = StringBuffer('$_xmlHead<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Default Extension="png" ContentType="image/png"/>'
      '<Default Extension="jpeg" ContentType="image/jpeg"/>'
      '<Override PartName="/ppt/presentation.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml"/>'
      '<Override PartName="/ppt/slideMasters/slideMaster1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideMaster+xml"/>'
      '<Override PartName="/ppt/slideLayouts/slideLayout1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideLayout+xml"/>'
      '<Override PartName="/ppt/theme/theme1.xml" ContentType="application/vnd.openxmlformats-officedocument.theme+xml"/>');
  final presRels = <(String, String, String)>[
    ('rId1', 'slideMaster', 'slideMasters/slideMaster1.xml'),
    ('rId2', 'theme', 'theme/theme1.xml'),
  ];
  final sldIds = StringBuffer();
  for (var i = 0; i < slides.length; i++) {
    final n = i + 1;
    final img = slides[i];
    ct.write('<Override PartName="/ppt/slides/slide$n.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slide+xml"/>');
    presRels.add(('rId${n + 2}', 'slide', 'slides/slide$n.xml'));
    sldIds.write('<p:sldId id="${255 + n}" r:id="rId${n + 2}"/>');
    final media = 'image$n.${img.ext}';
    z.bytes('ppt/media/$media', img.bytes);
    // Fit the picture inside the slide, centered.
    var w = slideW.toDouble(), h = w * img.height / img.width;
    if (h > slideH) {
      h = slideH.toDouble();
      w = h * img.width / img.height;
    }
    final x = ((slideW - w) / 2).round(), y = ((slideH - h) / 2).round();
    z.text('ppt/slides/slide$n.xml', '$_xmlHead<p:sld xmlns:a="$_nsA" xmlns:r="$_rel" xmlns:p="$_nsP"><p:cSld><p:spTree>$_emptyTree'
        '<p:pic><p:nvPicPr><p:cNvPr id="2" name="Picture $n"/><p:cNvPicPr><a:picLocks noChangeAspect="1"/></p:cNvPicPr><p:nvPr/></p:nvPicPr>'
        '<p:blipFill><a:blip r:embed="rId2"/><a:stretch><a:fillRect/></a:stretch></p:blipFill>'
        '<p:spPr><a:xfrm><a:off x="$x" y="$y"/><a:ext cx="${w.round()}" cy="${h.round()}"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr></p:pic>'
        '</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>');
    z.text('ppt/slides/_rels/slide$n.xml.rels', _rels([
      ('rId1', 'slideLayout', '../slideLayouts/slideLayout1.xml'),
      ('rId2', 'image', '../media/$media'),
    ]));
  }
  ct.write('</Types>');
  z.text('[Content_Types].xml', ct.toString());
  z.text('_rels/.rels', _rels([('rId1', 'officeDocument', 'ppt/presentation.xml')]));
  z.text('ppt/_rels/presentation.xml.rels', _rels(presRels));
  z.text('ppt/presentation.xml', '$_xmlHead<p:presentation xmlns:a="$_nsA" xmlns:r="$_rel" xmlns:p="$_nsP">'
      '<p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rId1"/></p:sldMasterIdLst>'
      '<p:sldIdLst>$sldIds</p:sldIdLst><p:sldSz cx="$slideW" cy="$slideH"/><p:notesSz cx="6858000" cy="9144000"/>'
      '</p:presentation>');
  z.text('ppt/slideMasters/slideMaster1.xml', '$_xmlHead<p:sldMaster xmlns:a="$_nsA" xmlns:r="$_rel" xmlns:p="$_nsP">'
      '<p:cSld><p:spTree>$_emptyTree</p:spTree></p:cSld>'
      '<p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2" accent3="accent3" '
      'accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/>'
      '<p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst></p:sldMaster>');
  z.text('ppt/slideMasters/_rels/slideMaster1.xml.rels', _rels([
    ('rId1', 'slideLayout', '../slideLayouts/slideLayout1.xml'),
    ('rId2', 'theme', '../theme/theme1.xml'),
  ]));
  z.text('ppt/slideLayouts/slideLayout1.xml', '$_xmlHead<p:sldLayout xmlns:a="$_nsA" xmlns:r="$_rel" xmlns:p="$_nsP" type="blank" preserve="1">'
      '<p:cSld name="Blank"><p:spTree>$_emptyTree</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>');
  z.text('ppt/slideLayouts/_rels/slideLayout1.xml.rels', _rels([('rId1', 'slideMaster', '../slideMasters/slideMaster1.xml')]));
  z.text('ppt/theme/theme1.xml', _theme());
  return z.build();
}
