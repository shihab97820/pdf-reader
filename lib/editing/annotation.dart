import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

enum AnnotType { highlight, underline, strikeout, ink, note, image }

/// One edit made on a page. All positions are normalized (0..1) relative to the page as it is
/// shown on screen (top-left origin), so they work at every zoom level.
class Annot {
  Annot({
    required this.type,
    required this.page,
    this.color = const Color(0xFFFFEB3B),
    this.strokeWidth = 0.004,
    List<Rect>? rects,
    List<List<Offset>>? strokes,
    this.box = Rect.zero,
    this.text = '',
    this.png,
    this.image,
    this.whiteout = false,
  })  : rects = rects ?? [],
        strokes = strokes ?? [];

  final AnnotType type;
  final int page; // 1-based
  Color color;
  double strokeWidth; // relative to page width
  final List<Rect> rects; // highlight / underline / strikeout
  final List<List<Offset>> strokes; // ink
  Rect box; // note / image
  String text; // note text
  Uint8List? png; // image content (signature, replaced text, note box)
  ui.Image? image; // decoded [png] for drawing on screen
  bool whiteout; // cover what is under [box] with white first (text replacement)
}

/// Draws [annots] for one page into [pageRect] on the viewer canvas.
void paintAnnots(Canvas canvas, Rect pageRect, Iterable<Annot> annots, {Annot? selected}) {
  Offset pt(Offset n) => Offset(pageRect.left + n.dx * pageRect.width, pageRect.top + n.dy * pageRect.height);
  Rect rc(Rect n) => Rect.fromPoints(pt(n.topLeft), pt(n.bottomRight));

  for (final a in annots) {
    switch (a.type) {
      case AnnotType.highlight:
        final paint = Paint()
          ..color = a.color.withValues(alpha: 0.4)
          ..blendMode = BlendMode.multiply;
        for (final r in a.rects) {
          canvas.drawRect(rc(r), paint);
        }
      case AnnotType.underline:
      case AnnotType.strikeout:
        for (final r in a.rects) {
          final rr = rc(r);
          final y = a.type == AnnotType.underline ? rr.bottom : rr.center.dy;
          final paint = Paint()
            ..color = a.color
            ..strokeWidth = (rr.height * 0.08).clamp(1.0, 6.0);
          canvas.drawLine(Offset(rr.left, y), Offset(rr.right, y), paint);
        }
      case AnnotType.ink:
        final paint = Paint()
          ..color = a.color
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = a.strokeWidth * pageRect.width;
        for (final s in a.strokes) {
          if (s.isEmpty) continue;
          final path = Path()..moveTo(pt(s.first).dx, pt(s.first).dy);
          for (final p in s.skip(1)) {
            path.lineTo(pt(p).dx, pt(p).dy);
          }
          if (s.length == 1) path.lineTo(pt(s.first).dx + 0.1, pt(s.first).dy);
          canvas.drawPath(path, paint);
        }
      case AnnotType.note:
      case AnnotType.image:
        final r = rc(a.box);
        if (a.whiteout) canvas.drawRect(r, Paint()..color = Colors.white);
        final img = a.image;
        if (img != null) {
          canvas.drawImageRect(
            img,
            Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
            r,
            Paint()..filterQuality = FilterQuality.medium,
          );
        }
    }
    if (identical(a, selected)) {
      final b = boundsOf(a);
      canvas.drawRect(
        rc(b).inflate(3),
        Paint()
          ..color = Colors.blue
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }
  }
}

/// Normalized bounding box of an annotation.
Rect boundsOf(Annot a) {
  switch (a.type) {
    case AnnotType.highlight:
    case AnnotType.underline:
    case AnnotType.strikeout:
      if (a.rects.isEmpty) return Rect.zero;
      return a.rects.reduce((x, y) => x.expandToInclude(y));
    case AnnotType.ink:
      double l = 1, t = 1, r = 0, b = 0;
      for (final s in a.strokes) {
        for (final p in s) {
          if (p.dx < l) l = p.dx;
          if (p.dy < t) t = p.dy;
          if (p.dx > r) r = p.dx;
          if (p.dy > b) b = p.dy;
        }
      }
      if (r < l) return Rect.zero;
      return Rect.fromLTRB(l, t, r, b);
    case AnnotType.note:
    case AnnotType.image:
      return a.box;
  }
}

/// Moves an annotation by a normalized offset.
void moveAnnot(Annot a, Offset d) {
  switch (a.type) {
    case AnnotType.highlight:
    case AnnotType.underline:
    case AnnotType.strikeout:
      for (var i = 0; i < a.rects.length; i++) {
        a.rects[i] = a.rects[i].shift(d);
      }
    case AnnotType.ink:
      for (final s in a.strokes) {
        for (var i = 0; i < s.length; i++) {
          s[i] = s[i] + d;
        }
      }
    case AnnotType.note:
    case AnnotType.image:
      a.box = a.box.shift(d);
  }
}

Future<ui.Image> decodePng(Uint8List png) async {
  final codec = await ui.instantiateImageCodec(png);
  final frame = await codec.getNextFrame();
  return frame.image;
}
