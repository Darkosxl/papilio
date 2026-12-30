import 'package:papilio/data/blocks.dart';
import 'package:papilio/data/models.dart';

/// What a part of an answer rests on.
enum Basis {
  /// This article.
  article,

  /// General knowledge; it is not in the article.
  general,

  /// Nothing: the article does not say.
  silent;

  static Basis of(Object? name) => values.asNameMap()[name] ?? general;
}

class AnswerPart {
  const AnswerPart(this.basis, this.blocks, this.passages);
  final Basis basis;

  /// Only paragraphs and formulas.
  final List<Block> blocks;
  final List<Passage> passages;

  static List<AnswerPart> read(Object? answer) => [
        for (final p in answer is List ? answer : const [])
          if (p is Json) AnswerPart(Basis.of(p['part']), parseBlocks(p['blocks']), Passage.read(p['passages'])),
      ];
}

/// Where to jump to in the article. [block] and [inner] count as the server
/// does; [at] and [innerAt] are the same places in [FullPiece.body] and in the
/// blocks of that fold. A [block] of -1 is the abstract.
typedef PassagePlace = ({int block, int? inner, int at, int? innerAt});

/// Words of the article that an answer rests on.
class Passage {
  const Passage(this.text, this.block, this.inner);
  final String text;
  final int block;
  final int? inner;

  static List<Passage> read(Object? json) => [
        for (final p in json is List ? json : const [])
          if (p is Json && p['text'] is String && p['block'] is int) Passage(p['text'] as String, p['block'] as int, p['inner'] as int?),
      ];

  /// Null when these words are not in the text as it is on the phone now, and
  /// for a PDF. A changed text may have moved them: they are looked for.
  PassagePlace? placeIn(FullPiece p) {
    if (p.gone || p.text != 'full') return null;
    final all = _places(p).toList(), words = _letters(text);
    if (words.isEmpty) return null;
    bool here(PassagePlace x) => x.block == block && x.inner == inner;
    for (final (place, there) in [...all.where((x) => here(x.$1)), ...all.where((x) => !here(x.$1))]) {
      if (_letters(there).contains(words)) return place;
    }
    return null;
  }

  static Iterable<(PassagePlace, String)> _places(FullPiece p) sync* {
    if (p.abstract.isNotEmpty) yield ((block: -1, inner: null, at: -1, innerAt: null), plain(p.abstract));
    final raw = p.json['body'] as List;
    for (final (i, b) in p.body.indexed) {
      final block = p.places[i];
      if (b is Fold) {
        yield ((block: block, inner: null, at: i, innerAt: null), plain(b.title));
        final inner = <int>[], blocks = parseBlocks((raw[block] as Map)['blocks'], at: inner);
        for (final (j, x) in blocks.indexed) {
          yield ((block: block, inner: inner[j], at: i, innerAt: j), wordsOf(x));
        }
      } else {
        yield ((block: block, inner: null, at: i, innerAt: null), wordsOf(b));
      }
    }
  }

  // signs and spaces are set differently here and there; the letters are not
  static String _letters(String s) => s.toLowerCase().replaceAll(_signs, '');
  static final _signs = RegExp(r'[^\p{L}\p{N}]+', unicode: true);
}

// The server's own rule for what is a formula (server/papilio/clean.py, TEX).
final _tex = RegExp(r'\$\$(.+?)\$\$|\\\[(.+?)\\\]|\\\((.+?)\\\)|(?<![\\$\w])\$(?=[^\s$])([^$\n]{1,200}?)(?<=[^\s\\])\$(?![\w$])', dotAll: true);
final _opens = RegExp(r'\$\$|\\\[|\\\(|(?<![\\$\w])\$(?=[^\s$]|$)|\\$|\*$', dotAll: true);
final _price = RegExp(r'^\$\d[\d.,]*\s+[a-zA-Z]{2,}');

/// The text of a part as far as it has come. While it still [comes], a formula
/// is held back from its opening sign on until it is whole, so its source is
/// never seen and nothing that stands on the screen changes. The words before
/// it stand already; what comes after it cannot be here before it is closed.
List<Block> partText(String text, {required bool comes}) {
  final out = <Block>[];
  final paragraphs = text.trim().split(RegExp(r'\n\s*\n'));
  for (final (i, p) in paragraphs.indexed) {
    _paragraph(p.replaceAll(RegExp(r'\*\*|`'), '').replaceAll(RegExp(r'\s+'), ' '), out, comes: comes && i == paragraphs.length - 1);
  }
  return out;
}

void _paragraph(String s, List<Block> out, {required bool comes}) {
  var run = <Run>[], at = 0;
  void end() {
    if (run.any((r) => r.text.trim().isNotEmpty)) out.add(Paragraph(run));
    run = [];
  }

  void say(String words) {
    if (run.isEmpty) words = words.trimLeft();
    if (words.isNotEmpty) run.add(Run(words));
  }

  for (final m in _tex.allMatches(s)) {
    // "$5-$" at the very end may still become "$5-$6"
    if (comes && m.group(4) != null && m.end == s.length) break;
    say(s.substring(at, m.start));
    at = m.end;
    final display = m.group(1) ?? m.group(2), tex = (display ?? m.group(3) ?? m.group(4)!).trim();
    if (display != null) {
      end();
      out.add(Formula(tex, tex, null));
    } else {
      run.add(Run(tex, tex: tex));
    }
  }
  var rest = s.substring(at);
  if (comes) {
    for (final m in _opens.allMatches(rest)) {
      final held = rest.substring(m.start);
      if (m.group(0) == r'$' && (held.length > 202 || _price.hasMatch(held))) continue; // money, not a formula
      rest = rest.substring(0, m.start);
      break;
    }
    rest = rest.trimRight();
  }
  say(rest);
  end();
}
