import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// Fonts offered when replacing text. Flutter shapes Bangla correctly, and the text is put into
/// the PDF as a sharp, high-resolution image so it looks the same in every PDF reader.
enum ReplaceFont {
  sans('Sans (Arial-like)', null),
  serif('Serif (Times-like)', 'serif'),
  mono('Monospace', 'monospace');

  const ReplaceFont(this.label, this.family);
  final String label;
  final String? family;
}

String? platformFamily(ReplaceFont f) {
  // Common font names on Windows and Android; Flutter falls back automatically (incl. Bangla).
  switch (f) {
    case ReplaceFont.sans:
      return null;
    case ReplaceFont.serif:
      return 'Times New Roman';
    case ReplaceFont.mono:
      return 'Courier New';
  }
}

/// Renders [text] into a PNG. [boxSize] is the size of the target area in PDF points; the image
/// is rendered at [scale]x for sharpness. Returns the PNG and its size in points.
Future<(Uint8List png, Size sizePt)> renderTextPng({
  required String text,
  required double fontSizePt,
  required Color color,
  required ReplaceFont font,
  bool bold = false,
  bool italic = false,
  Color? background,
  double maxWidthPt = 2000,
  double paddingPt = 0,
  double scale = 6,
}) async {
  final style = TextStyle(
    fontSize: fontSizePt * scale,
    color: color,
    fontWeight: bold ? FontWeight.bold : FontWeight.normal,
    fontStyle: italic ? FontStyle.italic : FontStyle.normal,
    fontFamily: platformFamily(font),
    fontFamilyFallback: const ['Nirmala UI', 'Vrinda', 'Noto Sans Bengali', 'Roboto', 'Arial'],
    height: 1.2,
  );
  final tp = TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.ltr)
    ..layout(maxWidth: maxWidthPt * scale);
  final pad = paddingPt * scale;
  final w = (tp.width + pad * 2).ceil().clamp(1, 8000);
  final h = (tp.height + pad * 2).ceil().clamp(1, 8000);
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  if (background != null) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Radius.circular(pad / 2)),
      Paint()..color = background,
    );
  }
  tp.paint(canvas, Offset(pad, pad));
  final img = await rec.endRecording().toImage(w, h);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  return (data!.buffer.asUint8List(), Size(w / scale, h / scale));
}
