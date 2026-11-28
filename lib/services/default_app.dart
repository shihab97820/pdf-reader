import 'dart:io' show File, Process;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/widgets.dart' as pw;

import 'platform_info.dart';

const _channel = MethodChannel('pdfreader/intent');

Future<String> _writeTestPdf(String dir) async {
  final doc = pw.Document();
  doc.addPage(pw.Page(
    build: (_) => pw.Center(
      child: pw.Column(mainAxisSize: pw.MainAxisSize.min, children: [
        pw.Text('PDF Reader', style: pw.TextStyle(fontSize: 32, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 12),
        pw.Text('If you can read this in PDF Reader, it is now your default PDF app.'),
      ]),
    ),
  ));
  final f = File(p.join(dir, 'Default reader test.pdf'));
  await f.parent.create(recursive: true);
  await f.writeAsBytes(await doc.save());
  return f.path;
}

Future<void> _info(BuildContext context, String title, String text, {String? action, Future<void> Function()? onAction}) {
  return showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: Text(text),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: Text(action == null ? 'OK' : 'Cancel')),
        if (action != null)
          FilledButton(
            onPressed: () async {
              Navigator.pop(c);
              await onAction?.call();
            },
            child: Text(action),
          ),
      ],
    ),
  );
}

/// Helps the user make PDF Reader the app that opens PDF (and Office) files.
/// Android and Windows do not allow apps to do this silently, so the system's own screen is shown.
Future<void> setAsDefaultReader(BuildContext context) async {
  if (isWeb) {
    await _info(context, 'Default reader', 'This works in the Android and Windows app, not in the browser preview.');
    return;
  }
  if (isAndroid) {
    Map<Object?, Object?>? info;
    try {
      info = await _channel.invokeMapMethod<Object?, Object?>('defaultPdfApp');
    } catch (_) {}
    if (!context.mounted) return;
    if (info?['isUs'] == true) {
      await _info(context, 'Default reader', 'PDF Reader is already your default app for PDF files.');
      return;
    }
    final other = info?['label'] as String?;
    final otherPkg = info?['package'] as String?;
    if (other != null && otherPkg != null) {
      await _info(
        context,
        'Change default app',
        'Right now "$other" opens PDF files.\n\n'
            '1. Tap "Open $other settings" below.\n'
            '2. Tap "Open by default" (or "Set as default").\n'
            '3. Tap "Clear defaults" (or turn it off).\n'
            '4. Come back here and tap "Set as default reader" again.',
        action: 'Open $other settings',
        onAction: () => _channel.invokeMethod('openAppSettings', otherPkg),
      );
      return;
    }
    await _info(
      context,
      'Set as default reader',
      'A test PDF will now open. Android will ask which app to use:\n\n'
          'choose "PDF Reader", then tap "Always".\n\n'
          'Do the same once for a Word, Excel or PowerPoint file if you want those too.',
      action: 'Continue',
      onAction: () async {
        final cache = await getTemporaryDirectory();
        final path = await _writeTestPdf(p.join(cache.path, 'opened'));
        await _channel.invokeMethod('viewWithSystem', p.basename(path));
      },
    );
    return;
  }
  if (isWindows) {
    await _info(
      context,
      'Set as default reader',
      'Windows will show "How do you want to open this file?".\n\n'
          'Choose "PDF Reader", then click "Always".\n\n'
          'If PDF Reader is not in the list, install it with PDF-Reader-Windows-Setup.exe '
          '(the portable ZIP version cannot be set as default).',
      action: 'Continue',
      onAction: () async {
        final tmp = await getTemporaryDirectory();
        final path = await _writeTestPdf(p.join(tmp.path, 'pdf_reader'));
        final r = await Process.run('rundll32.exe', ['shell32.dll,OpenAs_RunDLL', path]);
        if (r.exitCode != 0) {
          await Process.run('cmd', ['/c', 'start', '', 'ms-settings:defaultapps?registeredAppUser=PDF Reader']);
        }
      },
    );
  }
}
