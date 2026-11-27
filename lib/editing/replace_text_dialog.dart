import 'package:material_ui/material_ui.dart';

import '../services/bijoy.dart';
import 'text_render.dart';

class ReplaceResult {
  ReplaceResult(this.text, this.size, this.font, this.bold, this.italic, this.color);
  final String text;
  final double size;
  final ReplaceFont font;
  final bool bold;
  final bool italic;
  final Color color;
}

/// Asks for the new text that will be placed over the old one.
class ReplaceTextDialog extends StatefulWidget {
  const ReplaceTextDialog({super.key, required this.initialText, required this.initialSize});
  final String initialText;
  final double initialSize;

  @override
  State<ReplaceTextDialog> createState() => _ReplaceTextDialogState();
}

class _ReplaceTextDialogState extends State<ReplaceTextDialog> {
  late final TextEditingController text = TextEditingController(text: widget.initialText);
  late double size = widget.initialSize.roundToDouble();
  ReplaceFont font = ReplaceFont.sans;
  bool bold = false;
  bool italic = false;
  Color color = Colors.black;

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Edit text'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'The old text in the box will be covered with white and your new text placed on top.',
                style: TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: text,
                autofocus: true,
                maxLines: 4,
                minLines: 1,
                decoration: InputDecoration(
                  labelText: 'New text (English or Bangla)',
                  border: const OutlineInputBorder(),
                  suffixIcon: IconButton(
                    tooltip: 'Convert Bijoy text to Unicode',
                    icon: const Icon(Icons.translate),
                    onPressed: () => setState(() => text.text = bijoyToUnicode(text.text)),
                  ),
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Text('Size'),
                  Expanded(
                    child: Slider(
                      min: 4,
                      max: 72,
                      divisions: 68,
                      value: size.clamp(4, 72),
                      label: size.round().toString(),
                      onChanged: (v) => setState(() => size = v.roundToDouble()),
                    ),
                  ),
                  SizedBox(width: 32, child: Text('${size.round()}')),
                ],
              ),
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  DropdownButton<ReplaceFont>(
                    value: font,
                    onChanged: (v) => setState(() => font = v!),
                    items: [for (final f in ReplaceFont.values) DropdownMenuItem(value: f, child: Text(f.label))],
                  ),
                  FilterChip(label: const Text('Bold'), selected: bold, onSelected: (v) => setState(() => bold = v)),
                  FilterChip(label: const Text('Italic'), selected: italic, onSelected: (v) => setState(() => italic = v)),
                  for (final c in const [Colors.black, Color(0xFF1565C0), Color(0xFFC62828), Color(0xFF424242)])
                    InkWell(
                      onTap: () => setState(() => color = c),
                      child: Icon(color == c ? Icons.radio_button_checked : Icons.circle, color: c),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(8),
                color: Colors.white,
                child: Text(
                  text.text.isEmpty ? 'Preview' : text.text,
                  style: TextStyle(
                    fontSize: size.clamp(8, 32),
                    color: color,
                    fontWeight: bold ? FontWeight.bold : FontWeight.normal,
                    fontStyle: italic ? FontStyle.italic : FontStyle.normal,
                    fontFamily: platformFamily(font),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: () => Navigator.pop(context, ReplaceResult(text.text.trim(), size, font, bold, italic, color)),
          child: const Text('Place text'),
        ),
      ],
    );
  }
}
