import 'package:bookserver/data/word_document.dart';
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
      final controller = WordController(blocks, styles);
      addTearDown(controller.dispose);
      return controller
        ..updateSelection(const TextSelection(baseOffset: 0, extentOffset: 3));
    }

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
