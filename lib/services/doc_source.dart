import 'dart:io' show File;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:pdfrx/pdfrx.dart';

/// Where document bytes come from. On phone/PC: real files. In the browser preview there is no
/// file system, so opened files are kept in memory under a made-up path like "web/1/report.pdf".
class DocSource {
  DocSource._();

  static final Map<String, Uint8List> _web = {};
  static int _next = 0;

  /// Browser only: remember picked file bytes and return the path to open.
  static String addWebFile(String name, Uint8List bytes) {
    final path = 'web/${++_next}/$name';
    _web[path] = bytes;
    return path;
  }

  static bool exists(String path) => kIsWeb ? _web.containsKey(path) : File(path).existsSync();

  static Future<Uint8List> read(String path) async {
    if (kIsWeb) {
      final b = _web[path];
      if (b == null) throw StateError('File not available');
      return b;
    }
    return File(path).readAsBytes();
  }

  static int length(String path) {
    if (kIsWeb) return _web[path]?.length ?? 0;
    final f = File(path);
    return f.existsSync() ? f.lengthSync() : 0;
  }

  static Future<PdfDocument> openPdf(String path, {PdfPasswordProvider? passwordProvider}) {
    if (kIsWeb) {
      return PdfDocument.openData(_web[path]!, passwordProvider: passwordProvider, sourceName: '$path#${++_next}');
    }
    return PdfDocument.openFile(path, passwordProvider: passwordProvider);
  }

  static PdfDocumentRef ref(String path, {required int version, PdfPasswordProvider? passwordProvider}) {
    if (kIsWeb) {
      return PdfDocumentRefData(_web[path]!, sourceName: '$path#$version', passwordProvider: passwordProvider);
    }
    return PdfDocumentRefFile(path, passwordProvider: passwordProvider, key: PdfDocumentRefKey(path, [version]));
  }
}
