/// Bijoy (SutonnyMJ and other "MJ" ASCII fonts) <-> Unicode Bangla converter. Fully offline.
library;

const _reph = ''; // temporary marker for the Bijoy reph sign (©)

// Order matters only for documentation; matching is always longest-first.
const Map<String, String> _bijoyToUni = {
  // ---- conjuncts (multi-char Bijoy sequences) ----
  'i¨': 'র‍্য',
  'ª¨': '্র্য',
  '°': 'ক্ক',
  '±': 'ক্ট',
  '³': 'ক্ত',
  'K¡': 'ক্ব',
  '¯Œ': 'স্ক্র',
  'µ': 'ক্র',
  'K¬': 'ক্ল',
  '¶': 'ক্ষ',
  '·': 'ক্স',
  '¸': 'গু',
  '»': 'গ্ধ',
  'Mœ': 'গ্ন',
  'M¥': 'গ্ম',
  'Mø': 'গ্ল',
  '¼': 'ঙ্ক',
  '•¶': 'ঙ্ক্ষ',
  '•L': 'ঙ্খ',
  '½': 'ঙ্গ',
  '•N': 'ঙ্ঘ',
  '”P': 'চ্চ',
  '”Q': 'চ্ছ',
  '”Q¡': 'চ্ছ্ব',
  '”T': 'চ্ঞ',
  '¾¡': 'জ্জ্ব',
  '¾': 'জ্জ',
  'À': 'জ্ঝ',
  'Á': 'জ্ঞ',
  'R¡': 'জ্ব',
  'Â': 'ঞ্চ',
  'Ã': 'ঞ্ছ',
  'Ä': 'ঞ্জ',
  'Å': 'ঞ্ঝ',
  'Æ': 'ট্ট',
  'U¡': 'ট্ব',
  'U¥': 'ট্ম',
  'Ç': 'ড্ড',
  'È': 'ণ্ট',
  'É': 'ণ্ঠ',
  'Ý': 'ন্স',
  'Ê': 'ণ্ড',
  'š‘': 'ন্তু',
  'Y^': 'ণ্ব',
  'Ë¡': 'ত্ত্ব',
  'Ë': 'ত্ত',
  'Ì': 'ত্থ',
  'Z¥': 'ত্ম',
  'š—¡': 'ন্ত্ব',
  'Z¡': 'ত্ব',
  '_¡': 'থ্ব',
  '˜M': 'দ্গ',
  '˜N': 'দ্ঘ',
  'Ï': 'দ্দ',
  '×': 'দ্ধ',
  '˜¡': 'দ্ব',
  'Ø': 'দ্ব',
  '™¢': 'দ্ভ',
  'Ù': 'দ্ম',
  '`ª“': 'দ্রু',
  'aŸ': 'ধ্ব',
  'a¥': 'ধ্ম',
  '›U': 'ন্ট',
  '›V': 'ন্ঠ',
  'Ú': 'ন্ড',
  'š¿': 'ন্ত্র',
  'š—': 'ন্ত',
  '¯¿': 'স্ত্র',
  'Î': 'ত্র',
  'š’': 'ন্থ',
  '›`': 'ন্দ',
  '›Ø': 'ন্দ্ব',
  'Ü': 'ন্ধ',
  'bœ': 'ন্ন',
  'š^': 'ন্ব',
  'b¥': 'ন্ম',
  'Þ': 'প্ট',
  'ß': 'প্ত',
  'cœ': 'প্ন',
  'à': 'প্প',
  'cø': 'প্ল',
  'á': 'প্স',
  'd¬': 'ফ্ল',
  'â': 'ব্জ',
  'ã': 'ব্দ',
  'ä': 'ব্ধ',
  'eŸ': 'ব্ব',
  'eø': 'ব্ল',
  'å': 'ভ্র',
  'gœ': 'ম্ন',
  '¤ú': 'ম্প',
  'ç': 'ম্ফ',
  '¤^': 'ম্ব',
  '¤¢': 'ম্ভ',
  '¤£': 'ম্ভ্র',
  '¤§': 'ম্ম',
  '¤ø': 'ম্ল',
  'é': 'ল্ক',
  'ê': 'ল্গ',
  'ë': 'ল্ট',
  'ì': 'ল্ড',
  'í': 'ল্প',
  'î': 'ল্ফ',
  'j¦': 'ল্ব',
  'j¥': 'ল্ম',
  'jø': 'ল্ল',
  'ï': 'শু',
  'ð': 'শ্চ',
  'kœ': 'শ্ন',
  'k¦': 'শ্ব',
  'k¥': 'শ্ম',
  'kø': 'শ্ল',
  '®‹': 'ষ্ক',
  '®Œ': 'ষ্ক্র',
  'ó': 'ষ্ট',
  'ô': 'ষ্ঠ',
  'ò': 'ষ্ণ',
  '®ú': 'ষ্প',
  'õ': 'ষ্ফ',
  '®§': 'ষ্ম',
  '¯‹': 'স্ক',
  '÷': 'স্ট',
  'ö': 'স্খ',
  '¯—': 'স্ত',
  '¯‘': 'স্তু',
  '¯’': 'স্থ',
  'mœ': 'স্ন',
  '¯ú': 'স্প',
  'ù': 'স্ফ',
  '¯^': 'স্ব',
  '¯§': 'স্ম',
  '¯ø': 'স্ল',
  'û': 'হু',
  'nè': 'হ্ণ',
  'nŸ': 'হ্ব',
  'ý': 'হ্ন',
  'þ': 'হ্ম',
  'n¬': 'হ্ল',
  'ü': 'হৃ',
  'iƒ': 'রূ',
  'i“': 'রু',
  '¯“': 'স্তু',
  '¸“': 'গু',
  // ---- vowels ----
  'Av': 'আ',
  'A': 'অ',
  'B': 'ই',
  'C': 'ঈ',
  'D': 'উ',
  'E': 'ঊ',
  'F': 'ঋ',
  'G': 'এ',
  'H': 'ঐ',
  'I': 'ও',
  'J': 'ঔ',
  // ---- consonants ----
  'K': 'ক',
  'L': 'খ',
  'M': 'গ',
  'N': 'ঘ',
  'O': 'ঙ',
  'P': 'চ',
  'Q': 'ছ',
  'R': 'জ',
  'S': 'ঝ',
  'T': 'ঞ',
  'U': 'ট',
  'V': 'ঠ',
  'W': 'ড',
  'X': 'ঢ',
  'Y': 'ণ',
  'Z': 'ত',
  '_': 'থ',
  '`': 'দ',
  'a': 'ধ',
  'b': 'ন',
  'c': 'প',
  'd': 'ফ',
  'e': 'ব',
  'f': 'ভ',
  'g': 'ম',
  'h': 'য',
  'i': 'র',
  'j': 'ল',
  'k': 'শ',
  'l': 'ষ',
  'm': 'স',
  'n': 'হ',
  'o': 'ড়',
  'p': 'ঢ়',
  'q': 'য়',
  'r': 'ৎ',
  's': 'ং',
  't': 'ঃ',
  'u': 'ঁ',
  // ---- digits ----
  '0': '০',
  '1': '১',
  '2': '২',
  '3': '৩',
  '4': '৪',
  '5': '৫',
  '6': '৬',
  '7': '৭',
  '8': '৮',
  '9': '৯',
  // ---- vowel signs (kar) ----
  'v': 'া',
  'w': 'ি',
  'x': 'ী',
  'y': 'ু',
  'z': 'ু',
  '“': 'ু',
  '–': 'ু',
  '~': 'ূ',
  'ƒ': 'ূ',
  '‚': 'ূ',
  '„': 'ৃ',
  '…': 'ৃ',
  '†': 'ে',
  '‡': 'ে',
  'ˆ': 'ৈ',
  '‰': 'ৈ',
  'Š': 'ৗ',
  // ---- signs / partial conjunct forms ----
  '|': '।',
  '\\': 'ঃ',
  '&': '্‌',
  '^': '্ব',
  '‘': '্তু',
  '’': '্থ',
  '‹': '্ক',
  'Œ': '্ক্র',
  '—': '্ত',
  'Ÿ': '্ব',
  '¡': '্ব',
  '¢': '্ভ',
  '£': '্ভ্র',
  '¤': 'ম্',
  '¥': '্ম',
  '¦': '্ব',
  '§': '্ম',
  '¨': '্য',
  'ª': '্র',
  'Ö': '্র',
  '«': '্র',
  '¬': '্ল',
  '­': '্ল',
  '®': 'ষ্',
  '¯': 'স্',
  '©': _reph,
  'œ': '্ন',
  'ø': '্ল',
  '•': 'ঙ্',
  '”': 'চ্',
  '›': 'ন্',
  'š': 'ন্',
  '˜': 'দ্',
  '™': 'দ্',
  'Ò': '“',
  'Ó': '”',
  'Ô': '‘',
  'Õ': '’',
  'Ñ': '–',
};

const _consonants = 'কখগঘঙচছজঝঞটঠডঢণতথদধনপফবভমযরলশষসহড়ঢ়য়ৎ';
const _preKars = 'িেৈ';
const _kars = 'ািীুূৃেৈোৌৗ';
const _hasant = '্';

bool _isConsonant(String c) => c.isNotEmpty && _consonants.contains(c);

class _Trie {
  _Trie(Map<String, String> map) {
    for (final e in map.entries) {
      _map[e.key] = e.value;
      if (e.key.length > _maxLen) _maxLen = e.key.length;
    }
  }
  final Map<String, String> _map = {};
  int _maxLen = 1;

  String apply(String input) {
    final out = StringBuffer();
    var i = 0;
    while (i < input.length) {
      var matched = false;
      for (var len = _maxLen; len > 0; len--) {
        if (i + len > input.length) continue;
        final v = _map[input.substring(i, i + len)];
        if (v != null) {
          out.write(v);
          i += len;
          matched = true;
          break;
        }
      }
      if (!matched) {
        out.write(input[i]);
        i++;
      }
    }
    return out.toString();
  }
}

final _toUniTrie = _Trie(_bijoyToUni);

/// Converts Bijoy (SutonnyMJ) text to Unicode Bangla.
String bijoyToUnicode(String input) {
  var s = _toUniTrie.apply(input);
  final chars = s.split('');

  // 1) Bijoy writes ি ে ৈ BEFORE the consonant (cluster); Unicode needs them after.
  var i = 0;
  while (i < chars.length) {
    final c = chars[i];
    if (_preKars.contains(c) && i + 1 < chars.length && _isConsonant(chars[i + 1])) {
      var j = i + 1; // start of cluster
      var end = j + 1;
      while (end + 1 < chars.length && chars[end] == _hasant && _isConsonant(chars[end + 1])) {
        end += 2;
      }
      // move kar to just after the cluster
      chars.removeAt(i);
      chars.insert(end - 1, c);
      i = end;
      continue;
    }
    i++;
  }

  // 2) Bijoy writes the reph (র্) AFTER the cluster (and its vowel signs); Unicode needs it before.
  i = 0;
  while (i < chars.length) {
    if (chars[i] == _reph) {
      chars.removeAt(i);
      var k = i - 1;
      while (k >= 0 && (_kars.contains(chars[k]) || chars[k] == 'ঁ')) {
        k--;
      }
      // k is the last consonant of the cluster; walk back over "consonant ্" pairs.
      while (k - 2 >= 0 && chars[k - 1] == _hasant && _isConsonant(chars[k - 2])) {
        k -= 2;
      }
      if (k < 0) k = 0;
      chars.insertAll(k, ['র', _hasant]);
      i += 2;
      continue;
    }
    i++;
  }

  s = chars.join();
  // 3) Two-part vowel signs.
  s = s.replaceAll('ো', 'ো').replaceAll('ৌ', 'ৌ').replaceAll('অা', 'আ');
  s = s.replaceAll('্্', '্');
  return s;
}

// ------------------------------------------------------------------ Unicode -> Bijoy

final Map<String, String> _uniToBijoy = () {
  final m = <String, String>{};
  _bijoyToUni.forEach((bijoy, uni) {
    if (uni == _reph) return;
    // Keep the shortest Bijoy form (single glyphs are preferred).
    final existing = m[uni];
    if (existing == null || bijoy.length < existing.length) m[uni] = bijoy;
  });
  m['ু'] = 'y';
  m['ূ'] = '~';
  m['ৃ'] = '„';
  m['ে'] = '‡';
  m['ৈ'] = '‰';
  m['ঃ'] = 't';
  m['র্'] = '©';
  return m;
}();

final _toBijoyTrie = _Trie(_uniToBijoy);

/// Converts Unicode Bangla to Bijoy (for typing into SutonnyMJ documents).
String unicodeToBijoy(String input) {
  // Normalize two-part vowel signs to the single code points handled below.
  final s = input
      .replaceAll('ো', 'ো')
      .replaceAll('ৌ', 'ৌ')
      .replaceAll('ড়', 'ড়')
      .replaceAll('ঢ়', 'ঢ়')
      .replaceAll('য়', 'য়')
      .replaceAll('‌', '')
      .replaceAll('‍', '');
  final chars = s.split('');

  // Find clusters and reorder: reph to the end, pre-kars to the front.
  final out = <String>[];
  var i = 0;
  while (i < chars.length) {
    var hasReph = false;
    var j = i;
    if (j + 2 < chars.length && chars[j] == 'র' && chars[j + 1] == _hasant && _isConsonant(chars[j + 2])) {
      hasReph = true;
      j += 2;
    }
    if (j < chars.length && _isConsonant(chars[j])) {
      var end = j + 1;
      while (end + 1 < chars.length && chars[end] == _hasant && _isConsonant(chars[end + 1])) {
        end += 2;
      }
      final cluster = chars.sublist(j, end);
      final kars = <String>[];
      while (end < chars.length && (_kars.contains(chars[end]) || chars[end] == 'ঁ')) {
        kars.add(chars[end]);
        end++;
      }
      final pre = <String>[];
      final post = <String>[];
      for (final k in kars) {
        if (k == 'ো') {
          pre.add('ে');
          post.add('া');
        } else if (k == 'ৌ') {
          pre.add('ে');
          post.add('ৗ');
        } else if (_preKars.contains(k)) {
          pre.add(k);
        } else {
          post.add(k);
        }
      }
      out.addAll(pre);
      out.addAll(cluster);
      out.addAll(post);
      if (hasReph) out.add('');
      i = end;
      continue;
    }
    out.add(chars[i]);
    i++;
  }
  return _toBijoyTrie.apply(out.join()).replaceAll('', '©');
}

/// Rough check: does this text look like Bijoy-encoded Bangla (garbled Latin)?
bool looksLikeBijoy(String text) {
  if (text.isEmpty) return false;
  if (RegExp(r'[ঀ-৿]').hasMatch(text)) return false;
  final hits = RegExp(r'[Avw‡†©¨ª¯®Ö©ÖÕÔÓÒ~„]').allMatches(text).length;
  return hits >= 3 && hits * 20 >= text.length;
}
