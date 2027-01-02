/// The text of a piece: API.md's blocks and inline runs, parsed once.
/// Anything not known, or not in the agreed shape, is skipped.
library;

class Run {
  const Run(this.text,
      {this.bold = false, this.italic = false, this.code = false, this.sup = false, this.sub = false, this.href, this.tex});

  /// The words, or for a formula its plain-text form (`alt`).
  final String text;
  final bool bold, italic, code, sup, sub;
  final String? href;
  final String? tex;
}

typedef Inline = List<Run>;

sealed class Block {
  const Block();
}

class Heading extends Block {
  const Heading(this.level, this.text);
  final int level;
  final Inline text;
}

class Paragraph extends Block {
  const Paragraph(this.text);
  final Inline text;
}

class ListBlock extends Block {
  const ListBlock({required this.ordered, required this.start, required this.items});
  final bool ordered;
  final int start;
  final List<List<Block>> items;
}

class Quote extends Block {
  const Quote(this.blocks);
  final List<Block> blocks;
}

class Code extends Block {
  const Code(this.text);
  final String text;
}

class Formula extends Block {
  const Formula(this.tex, this.alt, this.label);
  final String tex, alt;
  final String? label;
}

class Picture {
  const Picture(this.src, this.width, this.height, this.alt);
  final String src;
  final double? width, height;
  final String? alt;
}

class Figure extends Block {
  const Figure(this.images, this.caption, this.label);
  final List<Picture> images;
  final Inline caption;
  final String? label;
}

class Cell {
  const Cell(this.text, {this.head = false, this.cols = 1, this.rows = 1});
  final Inline text;
  final bool head;
  final int cols, rows;
}

class TableBlock extends Block {
  const TableBlock(this.rows, this.caption, this.label);
  final List<List<Cell>> rows;
  final Inline caption;
  final String? label;
}

class Rule extends Block {
  const Rule();
}

/// A paper's appendix: closed at first, one line that opens.
class Fold extends Block {
  const Fold(this.title, this.blocks);
  final Inline title;
  final List<Block> blocks;
}

class Note {
  const Note(this.number, this.text);
  final String number;
  final Inline text;
}

class Notes extends Block {
  const Notes(this.items);
  final List<Note> items;
}

/// [at] takes the index each block had before unknown ones were left out.
List<Block> parseBlocks(Object? json, {List<int>? at}) {
  final out = <Block>[];
  for (final (i, b) in _list(json).indexed) {
    final block = _block(b);
    if (block == null) continue;
    out.add(block);
    at?.add(i);
  }
  return out;
}

Block? _block(Object? b) {
  if (b is! Map) return null;
  return switch (b['b']) {
    'h' => Heading(_int(b['level'], 2).clamp(2, 4), parseInline(b['t'])),
    'p' => Paragraph(parseInline(b['t'])),
    'list' => ListBlock(
        ordered: b['ordered'] == true,
        start: _int(b['start'], 1),
        items: [for (final i in _list(b['items'])) parseBlocks(i)],
      ),
    'quote' => Quote(parseBlocks(b['blocks'])),
    'code' => Code(_text(b['text'])),
    'math' => Formula(_text(b['tex']), _text(b['alt']), _maybe(b['label'])),
    'fig' => Figure([
        for (final i in _list(b['images']))
          if (i is Map && i['src'] is String) Picture(i['src'] as String, _size(i['w']), _size(i['h']), _maybe(i['alt'])),
      ], parseInline(b['caption']), _maybe(b['label'])),
    'table' => TableBlock([
        for (final r in _list(b['rows']))
          [
            for (final c in _list(r))
              if (c is Map)
                Cell(parseInline(c['t']),
                    head: c['head'] == true, cols: _int(c['cols'], 1).clamp(1, 50), rows: _int(c['rows'], 1).clamp(1, 500)),
          ],
      ], parseInline(b['caption']), _maybe(b['label'])),
    'rule' => const Rule(),
    'fold' => Fold(parseInline(b['t']), parseBlocks(b['blocks'])),
    'notes' => Notes([
        for (final n in _list(b['items']))
          if (n is Map) Note(_text(n['n']), parseInline(n['t'])),
      ]),
    _ => null,
  };
}

/// One picture as the server describes it, or null when it names no file.
Picture? parsePicture(Object? i) =>
    i is Map && i['src'] is String ? Picture(i['src'] as String, _size(i['w']), _size(i['h']), _maybe(i['alt'])) : null;

Inline parseInline(Object? json) => [
      for (final r in _list(json))
        if (r is Map)
          if (r['tex'] is String)
            Run(_maybe(r['alt']) ?? r['tex'] as String, tex: r['tex'] as String)
          else if (r['t'] is String)
            Run(r['t'] as String,
                bold: r['b'] == true,
                italic: r['i'] == true,
                code: r['code'] == true,
                sup: r['sup'] == true,
                sub: r['sub'] == true,
                href: _maybe(r['href'])),
    ];

/// The words of an inline text, formulas in their plain form.
String plain(Inline text) => text.map((r) => r.text).join();

/// All words of a block, those inside it too.
String wordsOf(Block b) => switch (b) {
      Heading(:final text) || Paragraph(:final text) => plain(text),
      ListBlock(:final items) => items.expand((i) => i).map(wordsOf).join(' '),
      Quote(:final blocks) => blocks.map(wordsOf).join(' '),
      Code(:final text) => text,
      Formula(:final alt) => alt,
      Figure(:final caption, :final label) => '${label ?? ''} ${plain(caption)}',
      TableBlock(:final rows, :final caption, :final label) =>
        '${label ?? ''} ${plain(caption)} ${rows.expand((r) => r).map((c) => plain(c.text)).join(' ')}',
      Rule() => '',
      Fold(:final title, :final blocks) => '${plain(title)} ${blocks.map(wordsOf).join(' ')}',
      Notes(:final items) => items.map((n) => '${n.number} ${plain(n.text)}').join(' '),
    };

List _list(Object? v) => v is List ? v : const [];
int _int(Object? v, int or) => v is num ? v.round() : or;
double? _size(Object? v) => v is num && v > 0 ? v.toDouble() : null;
String _text(Object? v) => v is String ? v : '';
String? _maybe(Object? v) => v is String && v.isNotEmpty ? v : null;
