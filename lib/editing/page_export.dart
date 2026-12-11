import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:pdfrx/pdfrx.dart';

/// Builds a new PDF from some pages of [source] (text stays real text, not a picture).
Future<Uint8List> pagesToPdf(PdfDocument source, List<int> pageNumbers) async {
  final out = await PdfDocument.createNew(sourceName: 'save-pages-${DateTime.now().microsecondsSinceEpoch}');
  try {
    out.pages = [for (final n in pageNumbers) source.pages[n - 1]];
    return await out.encodePdf();
  } finally {
    await out.dispose();
  }
}

Uint8List _encodeJpg((Uint8List, int, int) a) {
  final image = img.Image.fromBytes(width: a.$2, height: a.$3, bytes: a.$1.buffer, numChannels: 4);
  return img.encodeJpg(image, quality: 92);
}

/// Renders one page as a high-quality JPG (about 216 dpi, longest side at most 4000 px).
Future<Uint8List> pageToJpg(PdfPage page) async {
  var scale = 3.0;
  final longest = math.max(page.width, page.height);
  if (longest * scale > 4000) scale = 4000 / longest;
  final w = (page.width * scale).round(), h = (page.height * scale).round();
  final rendered = await page.render(
    width: w,
    height: h,
    fullWidth: w.toDouble(),
    fullHeight: h.toDouble(),
    backgroundColor: 0xFFFFFFFF,
  );
  if (rendered == null) throw StateError('Could not render page ${page.pageNumber}');
  final image = await rendered.createImage();
  rendered.dispose();
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  final iw = image.width, ih = image.height;
  image.dispose();
  return compute(_encodeJpg, (Uint8List.fromList(data!.buffer.asUint8List()), iw, ih));
}
