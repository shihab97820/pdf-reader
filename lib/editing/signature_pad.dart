import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Saved signatures live in the app's private folder (never uploaded anywhere).
class SignatureStore {
  static final List<Uint8List> _webSigs = [];
  static List<Uint8List> get webSignatures => _webSigs;

  static Future<Directory> _dir() async {
    final base = await getApplicationSupportDirectory();
    final d = Directory(p.join(base.path, 'signatures'));
    if (!d.existsSync()) d.createSync(recursive: true);
    return d;
  }

  static Future<List<File>> list() async {
    if (kIsWeb) return [];
    final d = await _dir();
    final files = d.listSync().whereType<File>().where((f) => f.path.endsWith('.png')).toList()
      ..sort((a, b) => b.path.compareTo(a.path));
    return files;
  }

  static Future<void> save(Uint8List png) async {
    if (kIsWeb) {
      _webSigs.add(png);
      return;
    }
    final d = await _dir();
    final f = File(p.join(d.path, 'sig_${DateTime.now().millisecondsSinceEpoch}.png'));
    await f.writeAsBytes(png);
  }
}

/// Lets the user pick a saved signature or draw a new one. Returns PNG bytes.
Future<Uint8List?> pickSignature(BuildContext context) {
  return showDialog<Uint8List>(context: context, builder: (c) => const _SignatureDialog());
}

class _SignatureDialog extends StatefulWidget {
  const _SignatureDialog();

  @override
  State<_SignatureDialog> createState() => _SignatureDialogState();
}

class _SignatureDialogState extends State<_SignatureDialog> {
  List<File> saved = [];
  bool drawing = false;
  final strokes = <List<Offset>>[];
  Color color = const Color(0xFF0D47A1);

  @override
  void initState() {
    super.initState();
    SignatureStore.list().then((v) {
      if (!mounted) return;
      setState(() {
        saved = v;
        drawing = v.isEmpty;
      });
    });
  }

  Future<Uint8List?> _export(Size size) async {
    if (strokes.every((s) => s.isEmpty)) return null;
    // Crop to the drawn area and render at 3x.
    double l = double.infinity, t = double.infinity, r = 0, b = 0;
    for (final s in strokes) {
      for (final o in s) {
        l = o.dx < l ? o.dx : l;
        t = o.dy < t ? o.dy : t;
        r = o.dx > r ? o.dx : r;
        b = o.dy > b ? o.dy : b;
      }
    }
    const pad = 6.0, scale = 3.0;
    l -= pad;
    t -= pad;
    r += pad;
    b += pad;
    final w = ((r - l) * scale).ceil(), h = ((b - t) * scale).ceil();
    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec)..scale(scale);
    canvas.translate(-l, -t);
    _paintStrokes(canvas, strokes, color);
    final img = await rec.endRecording().toImage(w, h);
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();
    return data!.buffer.asUint8List();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(drawing ? 'Draw your signature' : 'Choose a signature'),
      content: SizedBox(
        width: 420,
        height: 260,
        child: drawing ? _pad() : _savedList(),
      ),
      actions: drawing
          ? [
              TextButton(onPressed: () => setState(strokes.clear), child: const Text('Clear')),
              if (saved.isNotEmpty) TextButton(onPressed: () => setState(() => drawing = false), child: const Text('Back')),
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
              FilledButton(
                onPressed: () async {
                  final png = await _export(const Size(420, 220));
                  if (png == null) return;
                  await SignatureStore.save(png);
                  if (context.mounted) Navigator.pop(context, png);
                },
                child: const Text('Save & use'),
              ),
            ]
          : [
              TextButton(onPressed: () => setState(() => drawing = true), child: const Text('Draw new')),
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            ],
    );
  }

  Widget _pad() {
    return Column(
      children: [
        Row(
          children: [
            for (final c in const [Color(0xFF0D47A1), Color(0xFF000000), Color(0xFFB71C1C)])
              IconButton(
                icon: Icon(color == c ? Icons.radio_button_checked : Icons.circle, color: c),
                onPressed: () => setState(() => color = c),
              ),
            const Spacer(),
            const Text('Sign with finger or mouse', style: TextStyle(fontSize: 12)),
          ],
        ),
        Expanded(
          child: Container(
            decoration: BoxDecoration(color: Colors.white, border: Border.all(color: Colors.black26)),
            child: ClipRect(
              child: GestureDetector(
                onPanStart: (d) => setState(() => strokes.add([d.localPosition])),
                onPanUpdate: (d) => setState(() => strokes.last.add(d.localPosition)),
                child: CustomPaint(painter: _SigPainter(strokes, color), size: Size.infinite),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _savedList() {
    return GridView.count(
      crossAxisCount: 2,
      childAspectRatio: 2,
      mainAxisSpacing: 8,
      crossAxisSpacing: 8,
      children: [
        for (final f in saved)
          Stack(
            children: [
              Positioned.fill(
                child: InkWell(
                  onTap: () async {
                    final bytes = await f.readAsBytes();
                    if (mounted) Navigator.pop(context, bytes);
                  },
                  child: Container(
                    decoration: BoxDecoration(color: Colors.white, border: Border.all(color: Colors.black26)),
                    padding: const EdgeInsets.all(6),
                    child: Image.file(f, fit: BoxFit.contain),
                  ),
                ),
              ),
              Positioned(
                right: 0,
                top: 0,
                child: IconButton(
                  tooltip: 'Delete signature',
                  iconSize: 18,
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    await f.delete();
                    final v = await SignatureStore.list();
                    if (mounted) setState(() => saved = v);
                  },
                ),
              ),
            ],
          ),
      ],
    );
  }
}

void _paintStrokes(Canvas canvas, List<List<Offset>> strokes, Color color) {
  final paint = Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2.6
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  for (final s in strokes) {
    if (s.isEmpty) continue;
    final path = Path()..moveTo(s.first.dx, s.first.dy);
    for (final o in s.skip(1)) {
      path.lineTo(o.dx, o.dy);
    }
    if (s.length == 1) path.lineTo(s.first.dx + 0.5, s.first.dy);
    canvas.drawPath(path, paint);
  }
}

class _SigPainter extends CustomPainter {
  _SigPainter(this.strokes, this.color);
  final List<List<Offset>> strokes;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) => _paintStrokes(canvas, strokes, color);

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}
