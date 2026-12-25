import 'package:bookserver/data/presentation.dart';
import 'package:bookserver/data/presentation_edits.dart';
import 'package:bookserver/data/slide_preview.dart';
import 'package:bookserver/data/word_document.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/slides.dart' as made;

const _red = 0xFFFF0000;

Presentation _presentation(List<Map<String, Object?>> slides) =>
    Presentation.fromJson({
      'id': 1,
      'library_id': 9,
      'title': 'Trip',
      'updated_at': 1800000000,
      'can_manage': true,
      'kind': 'powerpoint',
      'revision': 3,
      'read_only': null,
      'width': 960,
      'height': 540.5,
      'backdrops': [
        [
          made.shape([0, 0, 960, 20], fill: _red),
        ],
      ],
      'slides': slides,
    });

SlideText _text(List<Map<String, Object?>> paragraphs) =>
    SlideText.fromJson(made.textBox(0, paragraphs));

SlideParagraph _plain(String text, [int level = 0]) =>
    SlideParagraph(level, [WordText(text)]);

/// Each piece of [text] with its colour, a list for each paragraph.
List<List<(String, int)>> _colors(SlideText text) => [
  for (final paragraph in text.paragraphs)
    [
      for (final (:span, :look) in paragraph.spans)
        (span is WordText ? span.text : '*', look.color),
    ],
];

void main() {
  test('reads a presentation, whole numbers for lengths included', () {
    final read = _presentation([
      made.slide(
        [
          made.shape(
            [1, 2, 3, 4],
            form: 'cloud',
            line: {'color': _red, 'width': 2},
            text: made.textBox(0, [made.paragraph('One')], anchor: 'middle'),
          ),
          made.shape([0, 0, 1, 1], placeholder: 'chart'),
        ],
        hidden: true,
        notes: made.textBox(1, [made.paragraph('Say hello')]),
      ),
      {...made.slide([]), 'backdrop': null},
    ]);
    expect((read.width, read.height, read.revision), (960, 540.5, 3));
    final [first, second] = read.slides;
    expect(first.behind.single.fill, _red);
    expect(second.behind, isEmpty);
    expect((first.hidden, second.hidden), (true, false));
    final [box, chart] = first.shapes;
    expect(box.form, SlideForm.rectangle, reason: 'one it does not know');
    expect(box.line, (color: _red, width: 2.0));
    expect(box.text!.anchor, SlideAnchor.middle);
    expect(box.text!.plain, [_plain('One')]);
    expect(chart.placeholder, 'chart');
    expect(first.notes!.number, 1);
    expect(() => Presentation.fromJson(const {}), throwsFormatException);
  });

  test('joins pieces that look the same', () {
    final joined = SlideParagraph(1, const [
      WordText('a'),
      WordText(''),
      WordText('b'),
      WordText('c', bold: true),
      WordKept(0),
      WordText('d', bold: true),
    ]);
    expect(joined.toJson(), {
      'level': 1,
      'spans': [
        {'type': 'text', 'text': 'ab', 'bold': false, 'italic': false},
        {'type': 'text', 'text': 'c', 'bold': true, 'italic': false},
        {'type': 'kept', 'kept': 0},
        {'type': 'text', 'text': 'd', 'bold': true, 'italic': false},
      ],
    });
  });

  group('the preview of a change', () {
    test('leaves letters that stayed as they looked', () {
      final text = _text([
        made.paragraph(
          '',
          spans: [
            {'type': 'text', 'text': 'red', 'size': 20, 'color': _red},
            {'type': 'text', 'text': ' black', 'size': 20, 'color': 0},
          ],
        ),
      ]);
      expect(_colors(preview(text, [_plain('redder black')])), [
        [('redder', _red), (' black', 0)],
      ]);
      expect(_colors(preview(text, [_plain('new')])).single.single.$2, _red);
      expect(_colors(preview(text, [_plain('')])), [<Object>[]]);
    });

    test('makes a new paragraph like the one above, and counts on', () {
      final text = _text([
        made.paragraph('one', bullet: '1.', numbered: true, color: _red),
        made.paragraph('two', bullet: '2.', numbered: true),
      ]);
      final shown = preview(text, [
        _plain('one'),
        _plain('new'),
        _plain('two'),
      ]);
      expect(
        [for (final one in shown.paragraphs) one.bullet],
        ['1.', '2.', '3.'],
      );
      expect(_colors(shown)[1], [('new', _red)]);
      expect(_colors(shown)[2], [('two', 0xFF000000)]);
    });

    test('takes the bullet and the margin of a level that is there', () {
      final text = _text([
        made.paragraph('one', bullet: '•'),
        made.paragraph('sub', level: 1, bullet: '–'),
      ]);
      final shown = preview(text, [
        _plain('one', 1),
        _plain('sub', 1),
      ]).paragraphs.first;
      expect((shown.bullet, shown.margin), ('–', 27));
      final deeper = preview(text, [_plain('one'), _plain('sub', 3)]);
      expect(deeper.paragraphs.last.margin, 81, reason: 'two steps further in');
      final emptied = preview(text, [_plain('one'), _plain('', 1)]);
      expect(emptied.paragraphs.last.bullet, isNull);
    });

    test('takes any number of paragraphs', () {
      final text = _text([made.paragraph('a'), made.paragraph('b')]);
      for (final now in [
        <String>['x'],
        ['a'],
        ['b'],
        ['a', 'a', 'b', 'b'],
        ['x', 'a', 'b'],
        ['a', 'b', 'x', 'y'],
        ['x', 'y', 'z'],
      ]) {
        final lines = [for (final line in now) _plain(line)];
        expect(preview(text, lines).plain, lines, reason: '$now');
      }
    });
  });

  group('unsaved changes', () {
    const box = (slide: 0, text: 0);
    const notes = (slide: 0, text: 1);
    Presentation says(String text, {List<Map<String, Object?>>? spans}) =>
        _presentation([
          made.slide([
            made.shape([
              0,
              0,
              9,
              9,
            ], text: made.textBox(0, [made.paragraph(text, spans: spans)])),
          ], notes: made.textBox(1, [made.paragraph('hello')])),
        ]);

    test('are the texts that differ from the file', () {
      final edits = PresentationEdits(says('a'))
        ..change(box, [_plain('b')])
        ..change(notes, [_plain('bye')]);
      expect(edits.isNotEmpty, isTrue);
      expect(edits.textAt(box), [_plain('b')]);
      edits.change(box, [_plain('a')]);
      expect(edits.send().single.toJson(), {
        'slide': 0,
        'text': 1,
        'paragraphs': [_plain('bye').toJson()],
      });
      edits.change(notes, [_plain('hello')]);
      expect(edits.isNotEmpty, isFalse);
      expect(edits.textAt((slide: 4, text: 0)), isNull);
    });

    test('keep what is typed during a save', () {
      final edits = PresentationEdits(says('a'))..change(box, [_plain('b')]);
      final sent = edits.send();
      edits.change(box, [_plain('bc')]);
      expect(edits.saved(sent, says('b')), isEmpty);
      expect(edits.send().single.paragraphs, [_plain('bc')]);
      expect(edits.saved(edits.send(), says('bc')), isEmpty);
      expect(edits.isNotEmpty, isFalse);
    });

    test('taken back during a save are a change again', () {
      final edits = PresentationEdits(says('a'))..change(box, [_plain('b')]);
      final sent = edits.send();
      edits
        ..change(box, [_plain('a')])
        ..saved(sent, says('b'));
      expect(edits.send().single.paragraphs, [_plain('a')]);
    });

    test('count what is kept anew once a piece of it is gone', () {
      Map<String, Object?> kept(int number) => {
        'type': 'kept',
        'kept': number,
        'kind': 'field',
        'text': '7',
        'size': 20,
        'color': 0,
      };
      final edits = PresentationEdits(says('', spans: [kept(0), kept(1)]))
        ..change(box, [
          SlideParagraph(0, const [WordKept(1)]),
        ]);
      final sent = edits.send();
      edits.change(box, [
        SlideParagraph(0, const [WordKept(1), WordText('x')]),
      ]);
      expect(edits.saved(sent, says('', spans: [kept(0)])), {box});
      expect(edits.send().single.paragraphs, [
        SlideParagraph(0, const [WordKept(0), WordText('x')]),
      ]);
    });
  });
}
