import 'dart:typed_data';

import 'package:pdfrx/pdfrx.dart';

import 'annotation.dart';

/// Browser preview: writing edits into a PDF needs the native PDFium library.
Future<Uint8List> writeAnnotations(String path, List<Annot> annots, {PdfPasswordProvider? passwordProvider}) {
  throw UnsupportedError('Saving edits works in the Android and Windows app, not in the browser preview.');
}
