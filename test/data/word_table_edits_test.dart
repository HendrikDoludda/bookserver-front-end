import 'dart:math';

import 'package:bookserver/data/word_document.dart';
import 'package:bookserver/data/word_table_edits.dart';
import 'package:flutter_test/flutter_test.dart';

WordParagraph _says(String text) =>
    WordParagraph(spans: [if (text.isNotEmpty) WordText(text)]);

/// A table of single cells with these texts, numbered as the server does.
WordTable _table(List<List<String>> rows) {
  var number = 0;
  return WordTable(
    number: 0,
    columns: [for (final _ in rows.first) 1000],
    rows: [
      for (final (row, texts) in rows.indexed)
        WordRow(
          number: row,
          cells: [
            for (final text in texts)
              WordCell(number: number++, blocks: [_says(text)]),
          ],
        ),
    ],
  );
}

/// The text at each place, a merged cell's at all of its.
List<List<String>> _shown(WordTable table) => [
  for (final row in table.places)
    [
      for (final place in row)
        place.cell.blocks
            .map(
              (block) => block is WordParagraph
                  ? block.spans.map((span) => (span as WordText).text).join()
                  : '#',
            )
            .join('/'),
    ],
];

void main() {
  final nine = _table([
    ['a1', 'b1', 'c1'],
    ['a2', 'b2', 'c2'],
    ['a3', 'b3', 'c3'],
  ]);
  TableRange range(int top, int left, int bottom, int right) =>
      (top: top, left: left, bottom: bottom, right: right);

  test('cells merge into the first, with their texts one below the other', () {
    final merged = nine.merged(range(0, 0, 1, 1))!;
    expect(_shown(merged), [
      ['a1/b1/a2/b2', 'a1/b1/a2/b2', 'c1'],
      ['a1/b1/a2/b2', 'a1/b1/a2/b2', 'c2'],
      ['a3', 'b3', 'c3'],
    ]);
    expect(merged.rows.first.cells.first.number, 0);
    expect(nine.merged(range(1, 1, 1, 1)), isNull, reason: 'one cell');

    final split = merged.split(merged.placed.first)!;
    expect(_shown(split), [
      ['a1/b1/a2/b2', '', 'c1'],
      ['', '', 'c2'],
      ['a3', 'b3', 'c3'],
    ]);
    expect(split.split(split.placed.first), isNull);
  });

  test('empty texts are left out, and a cell ends with a paragraph', () {
    WordTable of(List<WordBlock> one, List<WordBlock> two) => WordTable(
      number: 0,
      columns: const [1, 1],
      rows: [
        WordRow(
          number: 0,
          cells: [
            WordCell(number: 0, blocks: one),
            WordCell(number: 1, blocks: two),
          ],
        ),
      ],
    );
    List<WordBlock> merged(List<WordBlock> one, List<WordBlock> two) =>
        of(one, two).merged(range(0, 0, 0, 1))!.cells.single.blocks;

    const empty = WordParagraph();
    expect(merged(const [empty], [_says('x'), empty]), [_says('x')]);
    expect(merged(const [empty], const [empty, empty]), const [empty]);
    const inner = WordKept(0, kind: 'table');
    expect(merged(const [inner, empty], const [empty]), const [inner, empty]);
  });

  test('a selection grows to take in the whole of merged cells', () {
    final merged = nine.merged(range(0, 1, 1, 2))!;
    TableRange between(int one, int other) =>
        merged.rangeOf(merged.placeOf(one)!, merged.placeOf(other)!);
    expect(between(0, 1), range(0, 0, 1, 2));
    expect(between(7, 3), range(0, 0, 2, 2));
    expect(between(6, 6), range(2, 0, 2, 0));
  });

  test('a row goes in and out, never through a merged cell', () {
    final added = nine.withRow(1, like: 0)!;
    expect(_shown(added)[1], ['', '', '']);
    expect(added.rows.map((row) => row.number < 0), [
      false,
      true,
      false,
      false,
    ]);
    expect(_shown(added.withoutRows(range(1, 0, 1, 0))!), _shown(nine));
    expect(nine.withRow(3, like: 2)!.rows, hasLength(4));

    final tall = nine.merged(range(0, 0, 1, 0))!;
    expect(tall.withRow(1, like: 0), isNull);
    expect(tall.withoutRows(range(0, 1, 0, 1)), isNull);
    expect(tall.withoutRows(range(1, 1, 2, 1)), isNull);
    expect(tall.withRow(2, like: 1)!.rows, hasLength(4));
    expect(_shown(tall.withoutRows(range(0, 0, 1, 0))!), [
      ['a3', 'b3', 'c3'],
    ]);
    expect(nine.withoutRows(range(0, 0, 2, 0)), isNull, reason: 'all of it');
  });

  test('a column goes in and out, and the table stays as wide', () {
    final added = nine.withColumn(1, like: 0)!;
    expect(added.columns, [750, 750, 750, 750]);
    expect(_shown(added).first, ['a1', '', 'b1', 'c1']);
    final fewer = added.withoutColumns(range(0, 1, 0, 1))!;
    expect(_shown(fewer), _shown(nine));
    expect(fewer.columns, [750, 750, 750]);

    final wide = nine.merged(range(0, 0, 0, 1))!;
    expect(wide.withColumn(1, like: 0), isNull);
    expect(wide.withoutColumns(range(1, 0, 1, 0)), isNull);
    expect(_shown(wide.withColumn(2, like: 1)!), [
      ['a1/b1', 'a1/b1', '', 'c1'],
      ['a2', 'b2', '', 'c2'],
      ['a3', 'b3', '', 'c3'],
    ]);
    expect(nine.withoutColumns(range(0, 0, 0, 2)), isNull);
  });

  test('new cells take the fill and the style beside them, not the text', () {
    const last = WordParagraph(
      style: 'Mine',
      align: WordAlign.right,
      list: (numbered: true, level: 0),
      spans: [WordText('x')],
    );
    final one = WordTable(
      number: 0,
      columns: const [10],
      rows: const [
        WordRow(
          number: 0,
          cells: [
            WordCell(number: 0, fill: 0xFFFF0000, blocks: [last]),
          ],
        ),
      ],
    );
    for (final more in [
      one.withRow(1, like: 0)!.rows.last.cells.single,
      one.withColumn(1, like: 0)!.rows.single.cells.last,
    ]) {
      expect(more.fill, 0xFFFF0000);
      expect(more.blocks, const [
        WordParagraph(style: 'Mine', align: WordAlign.right),
      ]);
    }
  });

  test('a table grows no larger than Word and the server take', () {
    final wide = newTable(rows: 1, columns: 63, wide: 6300);
    expect(wide.withColumn(0, like: 0), isNull);
    final long = newTable(rows: 1000, columns: 2, wide: 100);
    expect(long.withRow(0, like: 0), isNull);
    expect(long.withColumn(0, like: 0), isNull);
  });

  test('any row of edits leaves a table without gaps, and as wide', () {
    final random = Random(5);
    var table = nine;
    var done = 0;
    for (var step = 0; step < 3000; step++) {
      final placed = table.placed;
      final one = placed[random.nextInt(placed.length)];
      final near = placed[random.nextInt(placed.length)];
      final within = table.rangeOf(one, random.nextBool() ? one : near);
      final sum = table.columns.fold(0, (sum, width) => sum + width);
      final kind = random.nextInt(8);
      final changed = switch (kind) {
        0 when table.rows.length < 9 => table.withRow(
          within.top,
          like: within.top,
        ),
        1 when table.rows.length < 9 => table.withRow(
          within.bottom + 1,
          like: within.bottom,
        ),
        2 when table.columns.length < 9 => table.withColumn(
          within.left,
          like: within.left,
        ),
        3 when table.columns.length < 9 => table.withColumn(
          within.right + 1,
          like: within.right,
        ),
        4 => table.withoutRows(within),
        5 => table.withoutColumns(within),
        6 => table.merged(within),
        7 => table.split(one),
        _ => null,
      };
      if (changed == null) {
        continue;
      }
      done++;
      // Places throws where a cell is missing or doesn't fit.
      final places = changed.places;
      expect(places.every((row) => row.length == changed.columns.length), true);
      final covered = changed.cells.fold(
        0,
        (sum, cell) => sum + cell.rows * cell.columns,
      );
      expect(covered, changed.rows.length * changed.columns.length);
      final numbers = changed.cells.map((cell) => cell.number);
      expect(numbers.toSet(), hasLength(numbers.length));
      // No column gets narrower than one unit, whatever that adds up to.
      if ((kind == 2 || kind == 3) && sum > 100) {
        expect(changed.columns.fold(0, (sum, width) => sum + width), sum);
      }
      table = changed;
    }
    expect(done, greaterThan(1000));
  });
}
