import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'doc_types.dart';

/// Finds every PDF / DOCX / XLSX / PPTX on the phone or PC (runs in the background).
class DeviceScanner {
  static List<String> defaultRoots() {
    if (kIsWeb) return [];
    if (Platform.isAndroid) {
      return ['/storage/emulated/0'];
    }
    if (Platform.isWindows) {
      final home = Platform.environment['USERPROFILE'];
      if (home == null) return [];
      final roots = <String>[];
      for (final sub in ['Desktop', 'Documents', 'Downloads', 'OneDrive', 'Pictures']) {
        final d = p.join(home, sub);
        if (Directory(d).existsSync()) roots.add(d);
      }
      return roots;
    }
    return [];
  }

  static Future<List<String>> scan(List<String> roots) {
    return compute(_scanSync, roots);
  }

  static List<String> _scanSync(List<String> roots) {
    final found = <String>{};
    final exts = supportedExtensions.map((e) => '.$e').toSet();
    for (final root in roots) {
      final pending = <Directory>[Directory(root)];
      while (pending.isNotEmpty) {
        final dir = pending.removeLast();
        List<FileSystemEntity> entries;
        try {
          entries = dir.listSync(followLinks: false);
        } catch (_) {
          continue;
        }
        for (final e in entries) {
          final name = p.basename(e.path);
          if (name.startsWith('.') || name.startsWith('~\$')) continue;
          if (e is Directory) {
            final lower = name.toLowerCase();
            // Skip app-private and system folders (slow and never contain user documents).
            if (Platform.isAndroid && e.path == '/storage/emulated/0/Android') continue;
            if (lower == 'node_modules' || lower == 'appdata' || lower == r'$recycle.bin') continue;
            pending.add(e);
          } else if (e is File) {
            if (exts.contains(p.extension(name).toLowerCase())) found.add(e.path);
          }
        }
      }
    }
    final list = found.toList();
    list.sort((a, b) => p.basename(a).toLowerCase().compareTo(p.basename(b).toLowerCase()));
    return list;
  }
}
