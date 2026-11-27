import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdf/pdf.dart' as pp;
import 'package:pdf/widgets.dart' as pw;

/// Renders pages one by one (shown in a dialog) and joins them into a PDF.
/// Text is kept as sharp images, so Bangla and every font look exactly like on screen.
///
/// If [pageCount] is null, [countPages] is called after the first page has been laid out.
Future<Uint8List?> exportPagesToPdf(
  BuildContext context, {
  required Size pageSize,
  required Widget Function(int index) buildPage,
  int? pageCount,
  int Function()? countPages,
}) {
  return showDialog<Uint8List>(
    context: context,
    barrierDismissible: false,
    builder: (c) => _ExportDialog(pageSize: pageSize, buildPage: buildPage, pageCount: pageCount, countPages: countPages),
  );
}

class _ExportDialog extends StatefulWidget {
  const _ExportDialog({required this.pageSize, required this.buildPage, this.pageCount, this.countPages});
  final Size pageSize;
  final Widget Function(int) buildPage;
  final int? pageCount;
  final int Function()? countPages;

  @override
  State<_ExportDialog> createState() => _ExportDialogState();
}

class _ExportDialogState extends State<_ExportDialog> {
  final _boundary = GlobalKey();
  int _index = 0;
  int? _count;
  bool _cancel = false;

  @override
  void initState() {
    super.initState();
    _count = widget.pageCount;
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  Future<void> _frame() async {
    await WidgetsBinding.instance.endOfFrame;
    await Future<void>.delayed(const Duration(milliseconds: 120));
    await WidgetsBinding.instance.endOfFrame;
  }

  Future<void> _run() async {
    final doc = pw.Document();
    try {
      await _frame();
      _count ??= widget.countPages?.call() ?? 1;
      if (_count! < 1) _count = 1;
      if (mounted) setState(() {});
      for (var i = 0; i < _count!; i++) {
        if (_cancel || !mounted) return;
        setState(() => _index = i);
        await _frame();
        final ro = _boundary.currentContext?.findRenderObject();
        if (ro is! RenderRepaintBoundary) continue;
        final img = await ro.toImage(pixelRatio: 2.0);
        final data = await img.toByteData(format: ui.ImageByteFormat.png);
        img.dispose();
        if (data == null) continue;
        final png = data.buffer.asUint8List();
        final w = widget.pageSize.width * 0.75, h = widget.pageSize.height * 0.75; // px -> pt
        doc.addPage(
          pw.Page(
            pageFormat: pp.PdfPageFormat(w, h),
            margin: pw.EdgeInsets.zero,
            build: (_) => pw.SizedBox(width: w, height: h, child: pw.Image(pw.MemoryImage(png), fit: pw.BoxFit.fill)),
          ),
        );
      }
      final bytes = await doc.save();
      if (mounted) Navigator.pop(context, Uint8List.fromList(bytes));
    } catch (_) {
      if (mounted) Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.pageSize;
    return AlertDialog(
      title: Text(_count == null ? 'Preparing…' : 'Creating PDF: page ${_index + 1} of $_count'),
      content: SizedBox(
        width: 320,
        height: 320 * size.height / size.width,
        child: FittedBox(
          fit: BoxFit.contain,
          child: RepaintBoundary(
            key: _boundary,
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.noScaling),
              child: SizedBox(
                width: size.width,
                height: size.height,
                child: ColoredBox(color: Colors.white, child: widget.buildPage(_index)),
              ),
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            _cancel = true;
            Navigator.pop(context);
          },
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
