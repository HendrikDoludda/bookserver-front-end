import 'package:bookserver/data/word_document.dart';
import 'package:bookserver/ui/reports/word_text.dart';
import 'package:fleather/fleather.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const one = WordParagraph(spans: [WordText('one')]);
  const empty = WordParagraph();

  group('blocks come back from the editor as they went in:', () {
    for (final (name, blocks) in <(String, List<WordBlock>)>[
      ('text', const [one]),
      ('an empty paragraph', const [empty]),
      ('empty paragraphs around text', const [empty, empty, one, empty, empty]),
      (
        'every heading',
        [
          for (var level = 1; level <= 6; level++)
            WordParagraph(heading: level, spans: const [WordText('title')]),
          const WordParagraph(heading: 1),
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
        'kept pieces in a line',
        const [
          WordParagraph(
            spans: [WordKept(0), WordText('x'), WordKept(1), WordKept(2)],
          ),
          WordParagraph(heading: 1, spans: [WordKept(3)]),
        ],
      ),
      (
        'kept blocks first, last and next to each other',
        const [WordKept(0), one, WordKept(1), WordKept(2)],
      ),
    ]) {
      test(name, () => expect(fromEditor(toEditor(blocks)), blocks));
    }
  });

  test('an empty document is an empty paragraph', () {
    expect(fromEditor(toEditor(const [])), const [empty]);
  });

  test('what a kept part is and says goes with it', () {
    final [block] = fromEditor(
      toEditor(const [WordKept(4, kind: 'table', text: 'cell')]),
    );
    block as WordKept;
    expect((block.number, block.kind, block.text), (4, 'table', 'cell'));
  });

  test('characters no file can hold are left out', () {
    final document = toEditor(const [one])
      ..insert(3, 'a\u0000\u000b\r\ufffc\tb');
    expect(fromEditor(document), const [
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
    expect(renumbered(now, saved), const [
      WordParagraph(spans: [WordKept(0), WordText('x')]),
      WordKept(1),
    ]);
    expect(keepsAll(saved, now), isFalse);
    expect(keepsAll(now, now), isTrue);
  });

  group('the controller', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    WordController controller(List<WordBlock> blocks) {
      final controller = WordController(blocks);
      addTearDown(controller.dispose);
      return controller
        ..updateSelection(const TextSelection(baseOffset: 0, extentOffset: 3));
    }

    test('formats only with what is saved', () {
      final editor = controller(const [one])
        ..formatSelection(ParchmentAttribute.underline)
        ..formatSelection(ParchmentAttribute.strikethrough)
        ..formatSelection(ParchmentAttribute.code)
        ..formatSelection(ParchmentAttribute.bq)
        ..formatSelection(ParchmentAttribute.indent.withLevel(1));
      expect(editor.document.toDelta(), toEditor(const [one]).toDelta());
    });

    test('a paragraph is a heading or an item, never both', () {
      final editor = controller(const [one])..setHeading(3);
      expect(editor.heading, 3);
      editor
        ..toggle(ParchmentAttribute.ul)
        ..indent(1);
      expect((editor.heading, editor.inList, editor.level), (null, true, 1));
      editor.setHeading(1);
      expect(
        editor.document.toDelta(),
        toEditor(const [
          WordParagraph(heading: 1, spans: [WordText('one')]),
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
      expect(fromEditor(editor.document), const [
        WordParagraph(spans: [WordText('* https://a.b ')]),
      ]);
    });
  });
}
