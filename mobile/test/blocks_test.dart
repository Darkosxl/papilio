import 'package:flutter_test/flutter_test.dart';
import 'package:papilio/data/blocks.dart';

void main() {
  Block one(Object b) => parseBlocks([b]).single;
  const words = [{'t': 'Plain '}, {'t': 'bold', 'b': true}, {'t': 'it', 'i': true}, {'tex': r'\alpha_i', 'alt': 'αᵢ'}];

  test('inline runs', () {
    final r = parseInline([...words, {'t': 'x', 'code': true}, {'t': '2', 'sup': true}, {'t': 'i', 'sub': true}, {'t': 'site', 'href': 'https://e.org'}, 7, {}]);
    expect(r, hasLength(8));
    expect(r[1].bold && r[2].italic && r[4].code && r[5].sup && r[6].sub, isTrue);
    expect(r[3].tex, r'\alpha_i');
    expect(r[7].href, 'https://e.org');
    expect(plain(r.take(4).toList()), 'Plain bolditαᵢ');
  });

  test('h and p', () {
    final h = one({'b': 'h', 'level': 3, 't': words}) as Heading;
    expect(h.level, 3);
    expect((one({'b': 'p', 't': words}) as Paragraph).text, hasLength(4));
  });

  test('list, nested', () {
    final l = one({
      'b': 'list', 'ordered': true, 'start': 3, //
      'items': [
        [{'b': 'p', 't': [{'t': 'a'}]}, {'b': 'list', 'ordered': false, 'items': [[{'b': 'p', 't': [{'t': 'b'}]}]]}],
      ],
    }) as ListBlock;
    expect([l.ordered, l.start], [true, 3]);
    final inner = l.items.single[1] as ListBlock;
    expect([inner.ordered, inner.start], [false, 1]);
    expect(plain((inner.items.single.single as Paragraph).text), 'b');
  });

  test('quote, code, rule', () {
    expect((one({'b': 'quote', 'blocks': [{'b': 'p', 't': words}]}) as Quote).blocks.single, isA<Paragraph>());
    expect((one({'b': 'code', 'text': 'a\n  b', 'lang': 'py'}) as Code).text, 'a\n  b');
    expect(one({'b': 'rule'}), isA<Rule>());
  });

  test('math', () {
    final m = one({'b': 'math', 'tex': 'x^2', 'alt': 'x²', 'label': '(3)'}) as Formula;
    expect([m.tex, m.alt, m.label], ['x^2', 'x²', '(3)']);
  });

  test('fig', () {
    final f = one({
      'b': 'fig', 'label': 'Figure 2', 'caption': words, //
      'images': [{'src': '/v1/media/a.webp', 'w': 1400, 'h': 700, 'alt': null}, {'w': 3}],
    }) as Figure;
    expect(f.images.single.width, 1400);
    expect(f.images.single.alt, isNull);
    expect([f.label, f.caption.length], ['Figure 2', 4]);
    expect((one({'b': 'fig', 'images': [], 'caption': null}) as Figure).caption, isEmpty);
  });

  test('table', () {
    final t = one({
      'b': 'table', //
      'rows': [[{'t': words, 'head': true, 'cols': 2, 'rows': 1}], [{'t': []}, {'t': [{'t': '1'}]}]],
    }) as TableBlock;
    expect([t.rows[0][0].head, t.rows[0][0].cols, t.rows[1][1].cols], [true, 2, 1]);
  });

  test('fold', () {
    final f = one({'b': 'fold', 't': [{'t': 'Appendix A'}], 'blocks': [{'b': 'p', 't': words}, {'b': 'rule'}]}) as Fold;
    expect([plain(f.title), f.blocks.length], ['Appendix A', 2]);
  });

  test('notes', () {
    final n = one({'b': 'notes', 'items': [{'n': '1', 't': words}]}) as Notes;
    expect(n.items.single.number, '1');
  });

  test('what is not known is skipped', () {
    expect(parseBlocks([{'b': 'hologram'}, 3, null, {'b': 'rule'}]), hasLength(1));
    expect(parseBlocks(null), isEmpty);
  });
}
