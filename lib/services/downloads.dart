import 'dart:io' show Directory, File, Platform, Process;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'platform_info.dart';

/// A file that was saved to Downloads.
class SavedFile {
  SavedFile({required this.name, required this.mime, this.localPath, this.bytes});

  /// The final file name in Downloads (may get " (1)" added if the name was taken).
  final String name;
  final String mime;

  /// A readable copy on this device (Windows: the file in Downloads; Android: a private copy).
  final String? localPath;

  /// Browser preview only: the file content.
  final Uint8List? bytes;

  bool get isPdf => mime == 'application/pdf';
}

/// Saves files straight into the Downloads folder (no "Save as" dialog).
class Downloads {
  Downloads._();

  static const _channel = MethodChannel('pdfreader/intent');

  static Future<SavedFile> save(String name, String mime, Uint8List bytes) async {
    if (kIsWeb) {
      // The browser puts it in its Downloads folder.
      await FilePicker.saveFile(fileName: name, bytes: bytes, mimeType: mime);
      return SavedFile(name: name, mime: mime, bytes: bytes);
    }
    if (isAndroid) {
      final r = await _channel.invokeMapMethod<String, Object?>('saveToDownloads', {
        'name': name,
        'mime': mime,
        'bytes': bytes,
      });
      final finalName = (r?['name'] as String?) ?? name;
      // Private copy, used for "Open" and "Share".
      final tmp = await getTemporaryDirectory();
      final copy = File(p.join(tmp.path, 'opened', finalName));
      await copy.parent.create(recursive: true);
      await copy.writeAsBytes(bytes, flush: true);
      return SavedFile(name: finalName, mime: mime, localPath: copy.path);
    }
    // Windows (and other desktops)
    Directory? dir;
    try {
      dir = await getDownloadsDirectory();
    } catch (_) {}
    dir ??= Directory(p.join(Platform.environment['USERPROFILE'] ?? Directory.current.path, 'Downloads'));
    await dir.create(recursive: true);
    final file = _unique(dir.path, name);
    await file.writeAsBytes(bytes, flush: true);
    return SavedFile(name: p.basename(file.path), mime: mime, localPath: file.path);
  }

  static File _unique(String dir, String name) {
    final base = p.basenameWithoutExtension(name), ext = p.extension(name);
    var f = File(p.join(dir, name));
    var i = 1;
    while (f.existsSync()) {
      f = File(p.join(dir, '$base ($i)$ext'));
      i++;
    }
    return f;
  }

  /// Can "Open" be offered for this file?
  static bool canOpen(SavedFile f) => !kIsWeb || f.isPdf;

  /// Opens an image with the system viewer (PDFs are opened inside the app by the caller).
  static Future<void> openWithSystem(SavedFile f) async {
    final path = f.localPath;
    if (path == null) return;
    if (isAndroid) {
      await _channel.invokeMethod('viewCached', {'name': p.basename(path), 'mime': f.mime});
    } else if (isWindows) {
      await Process.run('cmd', ['/c', 'start', '', path]);
    }
  }

  static Future<void> share(List<SavedFile> files) async {
    final x = <XFile>[
      for (final f in files)
        if (f.localPath != null)
          XFile(f.localPath!, mimeType: f.mime, name: f.name)
        else if (f.bytes != null)
          XFile.fromData(f.bytes!, mimeType: f.mime, name: f.name),
    ];
    if (x.isEmpty) return;
    await SharePlus.instance.share(ShareParams(files: x, fileNameOverrides: [for (final f in files) f.name]));
  }
}
