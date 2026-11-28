import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import '../services/doc_source.dart';

/// Reads an Office Open XML package (.docx / .xlsx / .pptx = a ZIP of XML files).
class OoxmlPackage {
  OoxmlPackage._(this._archive);
  final Archive _archive;

  static Future<OoxmlPackage> open(String path) async {
    final bytes = await DocSource.read(path);
    return OoxmlPackage._(ZipDecoder().decodeBytes(bytes));
  }

  ArchiveFile? _find(String name) {
    final n = name.startsWith('/') ? name.substring(1) : name;
    return _archive.findFile(n);
  }

  Uint8List? bytes(String name) {
    final f = _find(name);
    if (f == null) return null;
    return f.readBytes();
  }

  XmlDocument? xml(String name) {
    final b = bytes(name);
    if (b == null) return null;
    try {
      return XmlDocument.parse(_decodeUtf8(b));
    } catch (_) {
      return null;
    }
  }

  static String _decodeUtf8(Uint8List b) {
    var start = 0;
    if (b.length >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF) start = 3;
    return utf8.decode(b.sublist(start), allowMalformed: true);
  }

  /// Relationships of a part: id -> absolute target path inside the package.
  Map<String, String> rels(String partName) {
    final dir = p.posix.dirname(partName);
    final relName = p.posix.join(dir, '_rels', '${p.posix.basename(partName)}.rels');
    final doc = xml(relName);
    final out = <String, String>{};
    if (doc == null) return out;
    for (final r in doc.descendantElements.where((e) => e.name.local == 'Relationship')) {
      final id = r.getAttribute('Id');
      final target = r.getAttribute('Target');
      final mode = r.getAttribute('TargetMode');
      if (id == null || target == null || mode == 'External') continue;
      final abs = target.startsWith('/') ? target.substring(1) : p.posix.normalize(p.posix.join(dir, target));
      out[id] = abs;
    }
    return out;
  }
}

// ---------------------------------------------------------------- XML helpers (namespace-agnostic)

Iterable<XmlElement> kids(XmlElement? e, String local) =>
    e == null ? const [] : e.childElements.where((c) => c.name.local == local);

XmlElement? kid(XmlElement? e, String local) {
  if (e == null) return null;
  for (final c in e.childElements) {
    if (c.name.local == local) return c;
  }
  return null;
}

XmlElement? path(XmlElement? e, List<String> locals) {
  var cur = e;
  for (final l in locals) {
    cur = kid(cur, l);
    if (cur == null) return null;
  }
  return cur;
}

Iterable<XmlElement> desc(XmlElement? e, String local) =>
    e == null ? const [] : e.descendantElements.where((c) => c.name.local == local);

String? attr(XmlElement? e, String local) {
  if (e == null) return null;
  for (final a in e.attributes) {
    if (a.name.local == local) return a.value;
  }
  return null;
}

int? attrInt(XmlElement? e, String local) => int.tryParse(attr(e, local) ?? '');

/// 'on' unless the attribute val is false-ish (for <w:b/>, <w:b w:val="0"/> ...).
bool flagOn(XmlElement? e) {
  if (e == null) return false;
  final v = attr(e, 'val');
  return v == null || !(v == '0' || v == 'false' || v == 'none' || v == 'off');
}

const emuPerPt = 12700.0;
