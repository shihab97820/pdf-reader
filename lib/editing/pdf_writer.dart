import 'dart:ffi' as ffi;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ffi/ffi.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfium_dart/pdfium_dart.dart' as pdfium;
import 'package:pdfrx/pdfrx.dart';

import 'annotation.dart';

class _Bgra {
  _Bgra(this.bytes, this.width, this.height);
  final Uint8List bytes;
  final int width;
  final int height;
}

Future<_Bgra> _pngToBgra(Uint8List png) async {
  final codec = await ui.instantiateImageCodec(png);
  final img = (await codec.getNextFrame()).image;
  final data = await img.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
  final rgba = data!.buffer.asUint8List();
  final out = Uint8List(rgba.length);
  for (var i = 0; i < rgba.length; i += 4) {
    out[i] = rgba[i + 2];
    out[i + 1] = rgba[i + 1];
    out[i + 2] = rgba[i];
    out[i + 3] = rgba[i + 3];
  }
  final r = _Bgra(out, img.width, img.height);
  img.dispose();
  return r;
}

/// Maps normalized on-screen page coordinates to PDF user space (handles page rotation).
class _Mapper {
  _Mapper(this.l, this.b, this.r, this.t, this.rotation);
  final double l, b, r, t;
  final int rotation; // 0..3 (x90 clockwise)
  double get w => r - l;
  double get h => t - b;

  /// Width of the page as shown on screen, in points.
  double get shownWidth => rotation.isOdd ? h : w;

  (double, double) map(double nx, double ny) {
    switch (rotation & 3) {
      case 1:
        return (l + ny * w, b + nx * h);
      case 2:
        return (r - nx * w, b + ny * h);
      case 3:
        return (r - ny * w, t - nx * h);
      default:
        return (l + nx * w, t - ny * h);
    }
  }
}

/// Writes [annots] permanently into the PDF at [path] and returns the new PDF bytes.
/// The original file is not touched.
Future<Uint8List> writeAnnotations(String path, List<Annot> annots, {PdfPasswordProvider? passwordProvider}) async {
  final bitmaps = <Annot, _Bgra>{};
  for (final a in annots) {
    final png = a.png;
    if (png != null) bitmaps[a] = await _pngToBgra(png);
  }

  final doc = await PdfDocument.openFile(path, passwordProvider: passwordProvider);
  try {
    final byPage = <int, List<Annot>>{};
    for (final a in annots) {
      byPage.putIfAbsent(a.page, () => []).add(a);
    }

    await doc.useNativeDocumentHandle((handle) {
      final lib = pdfium.getPdfium();
      final document = pdfium.FPDF_DOCUMENT.fromAddress(handle);
      for (final entry in byPage.entries) {
        final page = lib.FPDF_LoadPage(document, entry.key - 1);
        if (page == ffi.nullptr) continue;
        try {
          final box = calloc<pdfium.FS_RECTF>();
          double l, b, r, t;
          if (lib.FPDF_GetPageBoundingBox(page, box) != 0) {
            l = box.ref.left;
            r = box.ref.right;
            t = box.ref.top;
            b = box.ref.bottom;
            if (t < b) (t, b) = (b, t);
          } else {
            l = 0;
            b = 0;
            r = lib.FPDF_GetPageWidthF(page);
            t = lib.FPDF_GetPageHeightF(page);
          }
          calloc.free(box);
          final m = _Mapper(l, b, r, t, lib.FPDFPage_GetRotation(page));
          for (final a in entry.value) {
            _writeOne(lib, document, page, m, a, bitmaps[a]);
          }
          lib.FPDFPage_GenerateContent(page);
        } finally {
          lib.FPDF_ClosePage(page);
        }
      }
    });
    return await doc.encodePdf();
  } finally {
    await doc.dispose();
  }
}

int _c(double v) => (v * 255).round().clamp(0, 255);

void _setStroke(pdfium.PDFium lib, pdfium.FPDF_PAGEOBJECT obj, Color c, double width) {
  lib.FPDFPageObj_SetStrokeColor(obj, _c(c.r), _c(c.g), _c(c.b), 255);
  lib.FPDFPageObj_SetStrokeWidth(obj, width);
  lib.FPDFPageObj_SetLineCap(obj, pdfium.FPDF_LINECAP_ROUND);
  lib.FPDFPageObj_SetLineJoin(obj, pdfium.FPDF_LINEJOIN_ROUND);
}

pdfium.FPDF_PAGEOBJECT _rectPath(pdfium.PDFium lib, _Mapper m, Rect n) {
  final p0 = m.map(n.left, n.top);
  final p1 = m.map(n.right, n.top);
  final p2 = m.map(n.right, n.bottom);
  final p3 = m.map(n.left, n.bottom);
  final path = lib.FPDFPageObj_CreateNewPath(p0.$1, p0.$2);
  lib.FPDFPath_LineTo(path, p1.$1, p1.$2);
  lib.FPDFPath_LineTo(path, p2.$1, p2.$2);
  lib.FPDFPath_LineTo(path, p3.$1, p3.$2);
  lib.FPDFPath_Close(path);
  return path;
}

void _writeOne(
  pdfium.PDFium lib,
  pdfium.FPDF_DOCUMENT document,
  pdfium.FPDF_PAGE page,
  _Mapper m,
  Annot a,
  _Bgra? bmp,
) {
  switch (a.type) {
    case AnnotType.highlight:
      final mode = 'Multiply'.toNativeUtf8();
      for (final r in a.rects) {
        final path = _rectPath(lib, m, r);
        lib.FPDFPageObj_SetFillColor(path, _c(a.color.r), _c(a.color.g), _c(a.color.b), 110);
        lib.FPDFPath_SetDrawMode(path, pdfium.FPDF_FILLMODE_WINDING, 0);
        lib.FPDFPageObj_SetBlendMode(path, mode.cast());
        lib.FPDFPage_InsertObject(page, path);
      }
      calloc.free(mode);
    case AnnotType.underline:
    case AnnotType.strikeout:
      for (final r in a.rects) {
        final y = a.type == AnnotType.underline ? r.bottom : r.center.dy;
        final s = m.map(r.left, y);
        final e = m.map(r.right, y);
        final path = lib.FPDFPageObj_CreateNewPath(s.$1, s.$2);
        lib.FPDFPath_LineTo(path, e.$1, e.$2);
        final heightPt = r.height * (m.rotation.isOdd ? m.w : m.h);
        _setStroke(lib, path, a.color, (heightPt * 0.08).clamp(0.5, 4.0));
        lib.FPDFPath_SetDrawMode(path, pdfium.FPDF_FILLMODE_NONE, 1);
        lib.FPDFPage_InsertObject(page, path);
      }
    case AnnotType.ink:
      for (final s in a.strokes) {
        if (s.isEmpty) continue;
        final p0 = m.map(s.first.dx, s.first.dy);
        final path = lib.FPDFPageObj_CreateNewPath(p0.$1, p0.$2);
        if (s.length == 1) {
          lib.FPDFPath_LineTo(path, p0.$1 + 0.1, p0.$2);
        }
        for (final p in s.skip(1)) {
          final q = m.map(p.dx, p.dy);
          lib.FPDFPath_LineTo(path, q.$1, q.$2);
        }
        _setStroke(lib, path, a.color, a.strokeWidth * m.shownWidth);
        lib.FPDFPath_SetDrawMode(path, pdfium.FPDF_FILLMODE_NONE, 1);
        lib.FPDFPage_InsertObject(page, path);
      }
    case AnnotType.note:
    case AnnotType.image:
      if (a.whiteout) {
        final path = _rectPath(lib, m, a.box);
        lib.FPDFPageObj_SetFillColor(path, 255, 255, 255, 255);
        lib.FPDFPath_SetDrawMode(path, pdfium.FPDF_FILLMODE_WINDING, 0);
        lib.FPDFPage_InsertObject(page, path);
      }
      if (bmp != null) _insertImage(lib, document, page, m, a.box, bmp);
      if (a.type == AnnotType.note && a.text.isNotEmpty) _insertNoteAnnot(lib, page, m, a);
  }
}

void _insertImage(
  pdfium.PDFium lib,
  pdfium.FPDF_DOCUMENT document,
  pdfium.FPDF_PAGE page,
  _Mapper m,
  Rect n,
  _Bgra bmp,
) {
  final buf = calloc<ffi.Uint8>(bmp.bytes.length);
  buf.asTypedList(bmp.bytes.length).setAll(0, bmp.bytes);
  final bitmap = lib.FPDFBitmap_CreateEx(bmp.width, bmp.height, pdfium.FPDFBitmap_BGRA, buf.cast(), bmp.width * 4);
  try {
    if (bitmap == ffi.nullptr) return;
    final obj = lib.FPDFPageObj_NewImageObj(document);
    if (obj == ffi.nullptr) return;
    if (lib.FPDFImageObj_SetBitmap(ffi.nullptr, 0, obj, bitmap) == 0) {
      lib.FPDFPageObj_Destroy(obj);
      return;
    }
    // Unit square -> box: origin at the box's bottom-left as shown on screen.
    final o = m.map(n.left, n.bottom);
    final xEnd = m.map(n.right, n.bottom);
    final yEnd = m.map(n.left, n.top);
    lib.FPDFImageObj_SetMatrix(
      obj,
      xEnd.$1 - o.$1,
      xEnd.$2 - o.$2,
      yEnd.$1 - o.$1,
      yEnd.$2 - o.$2,
      o.$1,
      o.$2,
    );
    lib.FPDFPage_InsertObject(page, obj);
  } finally {
    if (bitmap != ffi.nullptr) lib.FPDFBitmap_Destroy(bitmap);
    calloc.free(buf);
  }
}

void _insertNoteAnnot(pdfium.PDFium lib, pdfium.FPDF_PAGE page, _Mapper m, Annot a) {
  final annot = lib.FPDFPage_CreateAnnot(page, pdfium.FPDF_ANNOT_TEXT);
  if (annot == ffi.nullptr) return;
  try {
    final p = m.map(a.box.left, a.box.top);
    final rect = calloc<pdfium.FS_RECTF>();
    rect.ref.left = p.$1;
    rect.ref.top = p.$2;
    rect.ref.right = p.$1 + 18;
    rect.ref.bottom = p.$2 - 18;
    lib.FPDFAnnot_SetRect(annot, rect);
    calloc.free(rect);

    final units = a.text.codeUnits;
    final wide = calloc<ffi.Uint16>(units.length + 1);
    wide.asTypedList(units.length + 1)
      ..setAll(0, units)
      ..[units.length] = 0;
    final key = 'Contents'.toNativeUtf8();
    lib.FPDFAnnot_SetStringValue(annot, key.cast(), wide.cast());
    calloc.free(key);
    calloc.free(wide);
    lib.FPDFAnnot_SetColor(annot, pdfium.FPDFANNOT_COLORTYPE.FPDFANNOT_COLORTYPE_Color, 255, 220, 0, 255);
  } finally {
    lib.FPDFPage_CloseAnnot(annot);
  }
}
