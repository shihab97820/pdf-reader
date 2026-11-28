import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../app_controller.dart';
import '../office/office_screen.dart';
import '../services/file_actions.dart';
import 'converters.dart';

enum ConvertTarget {
  word('Convert to Word', 'PDF or pictures → DOCX', Icons.description_outlined, Color(0xFF2B579A)),
  pdf('Convert to PDF', 'Pictures, Word, Excel or PowerPoint → PDF', Icons.picture_as_pdf_outlined, Color(0xFFD93025)),
  image('Convert to Image', 'PDF pages → PNG pictures', Icons.image_outlined, Color(0xFF00897B)),
  ppt('Convert to PPT', 'PDF or pictures → PPTX slides', Icons.slideshow_outlined, Color(0xFFD24726)),
  excel('Convert to Excel', 'PDF tables and text → XLSX', Icons.table_chart_outlined, Color(0xFF217346));

  const ConvertTarget(this.title, this.subtitle, this.icon, this.color);
  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
}

/// The "Convert" section of the home screen. Everything runs on the device, offline.
class ConvertPanel extends StatefulWidget {
  const ConvertPanel({super.key});

  @override
  State<ConvertPanel> createState() => _ConvertPanelState();
}

class _ConvertPanelState extends State<ConvertPanel> {
  ConvertTarget target = ConvertTarget.word;
  final _status = ValueNotifier<String>('');

  @override
  void dispose() {
    _status.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------ actions

  Future<void> _selectPdf() async {
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['pdf']);
    if (files.isEmpty) return;
    final path = await pathOfPicked(files.first);
    if (path == null) return;
    final base = p.basenameWithoutExtension(files.first.name);
    switch (target) {
      case ConvertTarget.word:
        await _run(() => pdfToWord(path, progress: _progress), '$base.docx', _docx);
      case ConvertTarget.excel:
        await _run(() => pdfToExcel(path, progress: _progress), '$base.xlsx', _xlsx);
      case ConvertTarget.ppt:
        await _run(() => pdfToPowerPoint(path, progress: _progress), '$base.pptx', _pptx);
      case ConvertTarget.image:
        String ext = 'png';
        await _run(() async {
          final (bytes, e) = await pdfToImages(path, progress: _progress);
          ext = e;
          return bytes;
        }, () => '$base${ext == 'zip' ? ' (images).zip' : '.png'}', () => ext == 'zip' ? 'application/zip' : 'image/png');
      case ConvertTarget.pdf:
        break;
    }
  }

  Future<void> _selectImages() async {
    final files = await FilePicker.pickFiles(type: FileType.image);
    if (files.isEmpty) return;
    final inputs = <InputFile>[for (final f in files) InputFile(f.name, await f.readAsBytes())];
    final base = files.length == 1 ? p.basenameWithoutExtension(files.first.name) : 'Pictures';
    switch (target) {
      case ConvertTarget.pdf:
        await _run(() => imagesToPdf(inputs, progress: _progress), '$base.pdf', 'application/pdf');
      case ConvertTarget.word:
        await _run(() => imagesToWord(inputs, progress: _progress), '$base.docx', _docx);
      case ConvertTarget.ppt:
        await _run(() => imagesToPowerPoint(inputs, progress: _progress), '$base.pptx', _pptx);
      default:
        break;
    }
  }

  /// Word / Excel / PowerPoint -> PDF: opens the file and saves it as PDF.
  Future<void> _selectOffice() async {
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['docx', 'xlsx', 'pptx']);
    if (files.isEmpty) return;
    final path = await pathOfPicked(files.first);
    if (path == null || !mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        appBar: isDesktop ? AppBar(title: const Text('Convert to PDF')) : null,
        body: OfficeScreen(path: path, autoExportPdf: true),
      ),
    ));
  }

  static const _docx = 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
  static const _xlsx = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
  static const _pptx = 'application/vnd.openxmlformats-officedocument.presentationml.presentation';

  void _progress(String m) => _status.value = m;

  /// [name] and [mime] may be strings or functions returning strings (decided after converting).
  Future<void> _run(Future<Uint8List> Function() work, Object name, Object mime) async {
    _status.value = 'Starting…';
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (c) => PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(
            children: [
              const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 3)),
              const SizedBox(width: 18),
              Expanded(child: ValueListenableBuilder(valueListenable: _status, builder: (_, v, _) => Text(v))),
            ],
          ),
        ),
      ),
    );
    Uint8List? bytes;
    try {
      bytes = await work();
    } catch (e) {
      AppController.instance.showMessage('Conversion failed. The file may be damaged or protected.');
    } finally {
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
    }
    if (bytes == null) return;
    final fileName = name is String ? name : (name as String Function())();
    final mimeType = mime is String ? mime : (mime as String Function())();
    try {
      final uri = await FilePicker.saveFile(dialogTitle: 'Save converted file', fileName: fileName, bytes: bytes, mimeType: mimeType);
      if (uri == null) return;
      AppController.instance.showMessage('Saved: $fileName');
      if (!isWeb && uri.scheme == 'file' && !fileName.endsWith('.png') && !fileName.endsWith('.zip')) {
        unawaited(AppController.instance.open(uri.toFilePath()));
      }
    } catch (_) {
      AppController.instance.showMessage('Could not save the file.');
    }
  }

  // ------------------------------------------------------------ UI

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (leftLabel, leftAction, rightLabel, rightAction) = switch (target) {
      ConvertTarget.word => ('Select PDF', _selectPdf, 'Select Image', _selectImages),
      ConvertTarget.pdf => ('Select Word/Excel/PPT', _selectOffice, 'Select Image', _selectImages),
      ConvertTarget.image => ('Select PDF', _selectPdf, null, null),
      ConvertTarget.ppt => ('Select PDF', _selectPdf, 'Select Image', _selectImages),
      ConvertTarget.excel => ('Select PDF', _selectPdf, null, null),
    };
    return Column(
      children: [
        Expanded(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10, left: 4),
                    child: Text('Works offline. Your files never leave this device.', style: Theme.of(context).textTheme.bodySmall),
                  ),
                  for (final t in ConvertTarget.values) _option(t, scheme),
                ],
              ),
            ),
          ),
        ),
        SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Row(
                  children: [
                    Expanded(child: _bigButton(leftLabel, leftAction)),
                    if (rightLabel != null) ...[
                      const SizedBox(width: 12),
                      Expanded(child: _bigButton(rightLabel, rightAction!)),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _bigButton(String label, Future<void> Function() onTap) {
    return SizedBox(
      height: 48,
      child: FilledButton(
        style: FilledButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
        onPressed: () => onTap(),
        child: Text(label, textAlign: TextAlign.center, style: const TextStyle(fontSize: 15)),
      ),
    );
  }

  Widget _option(ConvertTarget t, ColorScheme scheme) {
    final selected = t == target;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: selected ? scheme.primaryContainer.withValues(alpha: 0.45) : scheme.surfaceContainerHighest.withValues(alpha: 0.6),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: selected ? scheme.primary : Colors.transparent, width: 1.4),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => setState(() => target = t),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            child: Row(
              children: [
                Icon(t.icon, color: t.color, size: 26),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(t.title, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: selected ? scheme.primary : null)),
                      const SizedBox(height: 2),
                      Text(t.subtitle, style: Theme.of(context).textTheme.bodySmall),
                    ],
                  ),
                ),
                if (selected) Icon(Icons.check, color: scheme.primary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
