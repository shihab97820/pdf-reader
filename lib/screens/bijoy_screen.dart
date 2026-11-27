import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../services/bijoy.dart';

/// Paste Bijoy (SutonnyMJ) text and get Unicode, or the other way round.
class BijoyScreen extends StatefulWidget {
  const BijoyScreen({super.key, this.initialText});
  final String? initialText;

  static Future<void> open(BuildContext context, {String? text}) {
    return Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => BijoyScreen(initialText: text)));
  }

  @override
  State<BijoyScreen> createState() => _BijoyScreenState();
}

class _BijoyScreenState extends State<BijoyScreen> {
  final input = TextEditingController();
  bool toUnicode = true;

  @override
  void initState() {
    super.initState();
    input.text = widget.initialText ?? '';
    input.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  String get output => toUnicode ? bijoyToUnicode(input.text) : unicodeToBijoy(input.text);

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (data?.text != null) input.text = data!.text!;
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: output));
    AppController.instance.showMessage('Converted text copied.');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Bijoy ↔ Unicode')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: true, label: Text('Bijoy → Unicode')),
                  ButtonSegment(value: false, label: Text('Unicode → Bijoy')),
                ],
                selected: {toUnicode},
                onSelectionChanged: (s) => setState(() => toUnicode = s.first),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Text(toUnicode ? 'Bijoy text' : 'Unicode text', style: theme.textTheme.titleSmall),
                  const Spacer(),
                  TextButton.icon(onPressed: _paste, icon: const Icon(Icons.content_paste), label: const Text('Paste')),
                  TextButton.icon(onPressed: input.clear, icon: const Icon(Icons.clear), label: const Text('Clear')),
                ],
              ),
              Expanded(
                child: TextField(
                  controller: input,
                  maxLines: null,
                  expands: true,
                  textAlignVertical: TextAlignVertical.top,
                  decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    hintText: toUnicode ? 'Paste Bijoy (SutonnyMJ) text here, e.g. Avwg evsjvq Mvb MvB' : 'Paste Unicode Bangla here',
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Text(toUnicode ? 'Unicode result' : 'Bijoy result', style: theme.textTheme.titleSmall),
                  const Spacer(),
                  FilledButton.icon(onPressed: _copy, icon: const Icon(Icons.copy), label: const Text('Copy')),
                ],
              ),
              const SizedBox(height: 4),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    border: Border.all(color: theme.colorScheme.outlineVariant),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(output, style: const TextStyle(fontSize: 18)),
                  ),
                ),
              ),
              if (!toUnicode)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'Bijoy text only looks right in a SutonnyMJ-type font (e.g. in MS Word).',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shows the text of one PDF page, converted from Bijoy to Unicode, so it can be read and copied.
class BijoyPageTextSheet extends StatelessWidget {
  const BijoyPageTextSheet({super.key, required this.pageNumber, required this.rawText});
  final int pageNumber;
  final String rawText;

  @override
  Widget build(BuildContext context) {
    final text = bijoyToUnicode(rawText);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('Page $pageNumber – Unicode text', style: Theme.of(context).textTheme.titleMedium),
                ),
                FilledButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: text));
                    AppController.instance.showMessage('Unicode text copied.');
                  },
                  icon: const Icon(Icons.copy),
                  label: const Text('Copy all'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: SingleChildScrollView(
                child: SelectableText(
                  text.trim().isEmpty ? 'No text found on this page (it may be a scanned image).' : text,
                  style: const TextStyle(fontSize: 18, height: 1.5),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
