import 'package:file_picker/file_picker.dart';
import 'package:pdf/pdf.dart' as pp;
import 'package:pdf/widgets.dart' as pw;

import '../app_controller.dart';
import 'doc_source.dart';
import 'doc_types.dart';

/// Turns a picked file into a path the app can open (browser: kept in memory).
Future<String?> pathOfPicked(PlatformFile f) async {
  if (isWeb || f.path == null) return DocSource.addWebFile(f.name, await f.readAsBytes());
  return f.path;
}

/// Shows the system "Open file" dialog and opens the chosen files.
Future<void> pickAndOpenFiles() async {
  try {
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: supportedExtensions);
    for (final f in files) {
      final path = await pathOfPicked(f);
      if (path != null) await AppController.instance.open(path);
    }
  } catch (e) {
    AppController.instance.showMessage('Could not open the file picker.');
  }
}

/// Browser preview: a small generated PDF to try the reader without uploading anything.
Future<void> openSamplePdf() async {
  final doc = pw.Document();
  for (var i = 1; i <= 6; i++) {
    doc.addPage(
      pw.Page(
        pageFormat: pp.PdfPageFormat.a4,
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text('Sample document - page $i', style: pw.TextStyle(fontSize: 26, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 16),
            for (var j = 0; j < 14; j++)
              pw.Padding(
                padding: const pw.EdgeInsets.only(bottom: 8),
                child: pw.Text(
                  'Paragraph ${j + 1}. This is sample text for testing search, selection, copy, zoom, '
                  'highlighting and the other tools of PDF Reader.',
                  style: const pw.TextStyle(fontSize: 13),
                ),
              ),
          ],
        ),
      ),
    );
  }
  final path = DocSource.addWebFile('sample.pdf', await doc.save());
  await AppController.instance.open(path);
}
