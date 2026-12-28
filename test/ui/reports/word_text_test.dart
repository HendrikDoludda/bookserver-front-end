import 'package:bookserver/data/word_document.dart';
import 'package:bookserver/data/word_table_edits.dart';
import 'package:bookserver/ui/reports/word_text.dart';
import 'package:fleather/fleather.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const one = WordParagraph(spans: [WordText('one')]);
  const empty = WordParagraph();
  const red = 0xFFFF0000;
  final styles = WordStyles([
    const WordStyle(id: 'Normal', name: 'Normal', isDefault: true),
    const WordStyle(
      id: 'Title',
      name: 'Title',
      next: 'Sub',
      align: WordAlign.center,
      look: WordLook(bold: true, color: red, font: 'Big', halfPoints: 56),
    ),
    const WordStyle(id: 'Sub', name: 'Subtitle'),
    const WordStyle(
      id: 'Bullets',
      name: 'List Bullet',
      list: (numbered: false, level: 1),
    ),
    for (var level = 1; level <= 6; level++)
      WordStyle(id: 'H$level', name: 'heading $level', heading: level),
  ]);

  group('blocks come back from the editor as they went in:', () {
    for (final (name, blocks) in <(String, List<WordBlock>)>[
      ('text', const [one]),
      ('an empty paragraph', const [empty]),
      ('empty paragraphs around text', const [empty, empty, one, empty, empty]),
      (
        'every heading',
        [
          for (var level = 1; level <= 6; level++)
            WordParagraph(
              heading: level,
              style: 'H$level',
              spans: const [WordText('title')],
            ),
          const WordParagraph(heading: 1, style: 'H1'),
        ],
      ),
      (
        'lists of every level',
        [
          for (var level = 0; level <= 8; level++) ...[
            WordParagraph(
              list: (numbered: false, level: level),
              spans: const [WordText('item')],
            ),
            WordParagraph(list: (numbered: true, level: level)),
          ],
        ],
      ),
      (
        'bold and italic',
        const [
          WordParagraph(
            spans: [
              WordText('a'),
              WordText('b', bold: true),
              WordText('c', italic: true),
              WordText('d', bold: true, italic: true),
              WordText('\te 😀'),
            ],
          ),
        ],
      ),
      (
        'every look, on, off or left to the style',
        const [
          WordParagraph(
            style: 'Title',
            align: WordAlign.left,
            spans: [
              WordText('a', bold: false, italic: false),
              WordText('b', underline: true, strikethrough: true),
              WordText('c', underline: false, color: red, highlight: red),
              WordText(
                'd',
                color: WordLook.plain,
                highlight: WordLook.plain,
                font: 'Arial',
                halfPoints: 23,
              ),
            ],
          ),
          WordParagraph(align: WordAlign.justify),
        ],
      ),
      (
        'kept pieces in a line',
        const [
          WordParagraph(
            spans: [WordKept(0), WordText('x'), WordKept(1), WordKept(2)],
          ),
          WordParagraph(heading: 1, style: 'H1', spans: [WordKept(3)]),
        ],
      ),
      (
        'kept blocks first, last and next to each other',
        const [WordKept(0), one, WordKept(1), WordKept(2)],
      ),
    ]) {
      test(name, () => expect(fromEditor(toEditor(blocks), styles), blocks));
    }
  });

  test('an empty document is an empty paragraph', () {
    expect(fromEditor(toEditor(const []), styles), const [empty]);
  });

  test('what a kept part is and says goes with it', () {
    final [block] = fromEditor(
      toEditor(const [WordKept(4, kind: 'table', text: 'cell')]),
      styles,
    );
    block as WordKept;
    expect((block.number, block.kind, block.text), (4, 'table', 'cell'));
  });

  test('characters no file can hold are left out', () {
    final document = toEditor(const [one])
      ..insert(3, 'a\u0000\u000b\r\ufffc\tb');
    expect(fromEditor(document, styles), const [
      WordParagraph(spans: [WordText('onea\tb')]),
    ]);
  });

  test('kept parts are counted anew after a save, and lost ones dropped', () {
    const now = [
      WordParagraph(spans: [WordKept(3), WordText('x'), WordKept(1)]),
      WordKept(5),
    ];
    const saved = [
      WordParagraph(spans: [WordKept(3)]),
      WordKept(5),
    ];
    expect(Renumbering(saved).of(now), const [
      WordParagraph(spans: [WordKept(0), WordText('x')]),
      WordKept(1),
    ]);
    expect(Renumbering(saved).changes(now), isTrue);
    expect(Renumbering(now).changes(now), isFalse);
  });

  group('a table', () {
    const inner = WordKept(1, kind: 'table');
    const table = WordTable(
      number: 1,
      columns: [100, 200],
      rows: [
        WordRow(
          number: 0,
          cells: [
            WordCell(
              number: 0,
              rows: 2,
              fill: red,
              blocks: [
                WordParagraph(spans: [WordKept(0)]),
              ],
            ),
            WordCell(number: 1, blocks: [inner, empty]),
          ],
        ),
        WordRow(
          number: 1,
          cells: [
            WordCell(number: 2, blocks: [one]),
          ],
        ),
      ],
    );

    test('comes back from the editor as it went in', () {
      for (final blocks in const [
        [WordKept(0), table, one],
        [table],
        [one, table, table],
      ]) {
        expect(fromEditor(toEditor(blocks), styles), blocks);
      }
    });

    test('has its rows, cells and what is kept in them counted anew', () {
      const row = WordRow(
        number: -7,
        cells: [
          WordCell(number: -8, blocks: [empty]),
          WordCell(number: -9, blocks: [empty]),
        ],
      );
      final [first, second] = table.rows;
      WordTable of(int number, List<WordRow> rows) =>
          WordTable(number: number, columns: table.columns, rows: rows);
      // A new row went in, and the first paragraph's kept thing out.
      final saved = [
        of(1, [
          WordRow(
            number: 0,
            cells: [
              first.cells[0].copyWith(blocks: const [empty]),
              first.cells[1],
            ],
          ),
          second,
          row,
        ]),
        of(-5, [row]),
      ];
      final numbers = Renumbering(saved);
      expect(numbers.changes(const [table]), isTrue);
      final [one as WordTable, two as WordTable] = numbers.of(saved);
      expect((one.number, two.number), (0, 1));
      expect(one.rows.map((row) => row.number), [0, 1, 2]);
      expect(one.cells.map((cell) => cell.number), [0, 1, 2, 3, 4]);
      expect(
        one.rows.first.cells[1].blocks.first,
        const WordKept(0, kind: 'table'),
      );
      expect((numbers.ofTable(-5), numbers.ofCell(-5, -9)), (1, 1));
      expect(Renumbering([one, two]).changes([one, two]), isFalse);

      // What an undo brought back since: the kept thing is gone, the rest is new.
      final back = numbers.of([
        of(1, [first, second]),
        of(9, [second]),
      ]);
      final [again as WordTable, lost as WordTable] = back;
      expect(again.rows.first.cells.first.blocks, const [empty]);
      expect(lost.number, isNegative);
      expect(lost.rows.single.number, isNegative);
      expect(lost.cells.single.number, isNegative);
      expect(lost.cells.single.blocks, const [
        WordParagraph(spans: [WordText('one')]),
      ]);
    });
  });

  group('the controller', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    WordController controller(List<WordBlock> blocks) {
      final controller = WordController(blocks, styles);
      addTearDown(controller.dispose);
      return controller
        ..updateSelection(const TextSelection(baseOffset: 0, extentOffset: 3));
    }

    group('puts in a table', () {
      WordTable small() => newTable(rows: 1, columns: 1, wide: 10);
      const title = WordParagraph(style: 'Title', spans: [WordText('t')]);
      final (first, second) = (small(), small());

      for (final (name, before, at, after)
          in <(String, List<WordBlock>, int, List<WordBlock>)>[
            ('below its line', [title, one], 0, [title, first, one]),
            (
              'above an empty one',
              [one, empty, one],
              4,
              [one, first, empty, one],
            ),
            ('at the end', [one, title], 5, [one, title, first, empty]),
            ('in an empty document', [empty], 0, [first, empty]),
            ('not on one below', [one, second], 0, [one, first, empty, second]),
            (
              'not on one above',
              [second, empty],
              2,
              [second, empty, first, empty],
            ),
            (
              'nor on the one it is at',
              [second],
              0,
              [second, empty, first, empty],
            ),
          ]) {
        test(name, () {
          final editor = controller(before)
            ..updateSelection(TextSelection.collapsed(offset: at))
            ..insertTable(first);
          expect(fromEditor(editor.document, styles), after);
        });
      }
    });

    test('changes and deletes a table, and its undo brings it back', () async {
      final table = newTable(rows: 1, columns: 1, wide: 10);
      final editor = controller([one, table, one]);
      Future<void> step() =>
          Future<void>.delayed(const Duration(milliseconds: 550));
      final filled = table.withCell(table.cells.single.withFill(0xFFFF0000));
      editor.changeTable(filled);
      await step();
      expect(editor.tableOf(table.number), (4, filled));
      editor.deleteTable(table.number);
      await step();
      expect(fromEditor(editor.document, styles), const [one, one]);
      editor.undo();
      expect(fromEditor(editor.document, styles), [one, filled, one]);
      editor.undo();
      expect(fromEditor(editor.document, styles), [one, table, one]);
      editor.redo();
      expect(editor.tableOf(table.number)!.$2, filled);

      final alone = controller([table])..deleteTable(table.number);
      expect(fromEditor(alone.document, styles), const [empty]);
      expect(alone.tableOf(table.number), isNull);
    });

    test('formats only with what is saved', () {
      final editor = controller(const [one])
        ..formatSelection(ParchmentAttribute.inlineCode)
        ..formatSelection(ParchmentAttribute.h1)
        ..formatSelection(ParchmentAttribute.code)
        ..formatSelection(ParchmentAttribute.bq)
        ..formatSelection(ParchmentAttribute.indent.withLevel(1));
      expect(editor.document.toDelta(), toEditor(const [one]).toDelta());
    });

    test('a paragraph is a heading or an item, never both', () {
      final editor = controller(const [one])..setStyle(styles.of('H3'));
      expect(editor.style.heading, 3);
      editor
        ..toggle(ParchmentAttribute.ul)
        ..indent(1);
      expect(
        (editor.style.heading, editor.inList, editor.level),
        (null, true, 1),
      );
      editor.setStyle(styles.of('H1'));
      expect(
        editor.document.toDelta(),
        toEditor(const [
          WordParagraph(heading: 1, style: 'H1', spans: [WordText('one')]),
        ]).toDelta(),
      );
    });

    test('a list ends with its indentation', () {
      final editor = controller(const [one])
        ..toggle(ParchmentAttribute.ol)
        ..indent(1)
        ..toggle(ParchmentAttribute.ol);
      expect(editor.document.toDelta(), toEditor(const [one]).toDelta());
    });

    test('an item goes no deeper than the deepest level', () {
      final editor = controller(const [
        WordParagraph(
          list: (numbered: false, level: 7),
          spans: [WordText('one')],
        ),
      ])..indent(1);
      expect((editor.level, editor.canIndent), (8, false));
      editor.indent(1);
      expect(editor.level, 8);
      editor.indent(-8);
      expect(editor.level, 0);
    });

    List<WordBlock> held(WordController editor) =>
        fromEditor(editor.document, styles);

    const titled = WordParagraph(style: 'Title', spans: [WordText('one')]);

    test('takes a look the style gives away, and leaves it to it again', () {
      final editor = controller(const [titled]);
      WordParagraph as(WordText text) =>
          WordParagraph(style: 'Title', spans: [text]);
      expect(editor.isOn(ParchmentAttribute.bold), isTrue);
      expect((editor.look.color, editor.look.halfPoints), (red, 56));
      editor.toggle(ParchmentAttribute.bold);
      expect(editor.isOn(ParchmentAttribute.bold), isFalse);
      expect(held(editor), [as(const WordText('one', bold: false))]);
      editor
        ..toggle(ParchmentAttribute.bold)
        ..setColor(null);
      expect(held(editor), [as(const WordText('one', color: WordLook.plain))]);
      editor
        ..setColor(red)
        ..setFont('Arial')
        ..setHalfPoints(20);
      expect(held(editor), [
        as(const WordText('one', font: 'Arial', halfPoints: 20)),
      ]);
      editor
        ..setFont('Big')
        ..setHalfPoints(56)
        ..setHighlight(null);
      expect(held(editor), const [titled]);
    });

    test('aligns a paragraph, against its style too', () {
      final editor = controller(const [titled]);
      expect(editor.align, WordAlign.center);
      editor.setAlign(WordAlign.left);
      expect(held(editor), const [
        WordParagraph(
          style: 'Title',
          align: WordAlign.left,
          spans: [WordText('one')],
        ),
      ]);
      editor.setAlign(WordAlign.center);
      expect(held(editor), const [titled]);
    });

    test('Enter after a title goes on in the style that follows it', () {
      for (final (style, next) in [
        ('Title', 'Sub'),
        ('Sub', 'Sub'),
        ('H1', null),
      ]) {
        final heading = styles.of(style).heading;
        final first = WordParagraph(
          style: style,
          heading: heading,
          spans: const [WordText('one')],
        );
        final editor = controller([first])..replaceText(3, 0, '\n');
        expect(held(editor), [first, WordParagraph(style: next)]);

        final split = controller([first])..replaceText(1, 0, '\n');
        WordParagraph part(String text) => first.withSpans([WordText(text)]);
        expect(held(split), [part('o'), part('ne')], reason: style);
      }
    });

    test('a style that lists brings its list and takes it along', () {
      final editor = controller(const [one])..setStyle(styles.of('Bullets'));
      expect(held(editor), const [
        WordParagraph(
          style: 'Bullets',
          list: (numbered: false, level: 1),
          spans: [WordText('one')],
        ),
      ]);
      editor.setStyle(styles.of(null));
      expect(held(editor), const [one]);
    });

    test('a list made of several paragraphs changes the headings alone', () {
      final editor =
          controller(const [
              WordParagraph(heading: 1, style: 'H1', spans: [WordText('one')]),
              WordParagraph(style: 'Sub', spans: [WordText('two')]),
            ])
            ..updateSelection(
              const TextSelection(baseOffset: 0, extentOffset: 6),
            )
            ..toggle(ParchmentAttribute.ul);
      const list = (numbered: false, level: 0);
      expect(held(editor), const [
        WordParagraph(list: list, spans: [WordText('one')]),
        WordParagraph(style: 'Sub', list: list, spans: [WordText('two')]),
      ]);
    });

    test('what is typed in Markdown stays as typed', () {
      final editor = controller(const [empty]);
      for (final (at, character) in '* https://a.b '.split('').indexed) {
        editor.replaceText(
          at,
          0,
          character,
          selection: TextSelection.collapsed(offset: at + 1),
        );
      }
      expect(fromEditor(editor.document, styles), const [
        WordParagraph(spans: [WordText('* https://a.b ')]),
      ]);
    });
  });
}
