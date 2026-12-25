import 'package:bookserver/data/presentation.dart';
import 'package:bookserver/data/word_document.dart';
import 'package:bookserver/ui/reports/slide_text.dart';
import 'package:fleather/fleather.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  SlideParagraph plain(String text, [int level = 0]) =>
      SlideParagraph(level, [WordText(text)]);

  SlideTextController editor(List<SlideParagraph> paragraphs) {
    final controller = SlideTextController(paragraphs);
    addTearDown(controller.dispose);
    return controller;
  }

  List<SlideParagraph> says(SlideTextController editor) =>
      slideParagraphs(editor.document);

  void type(SlideTextController editor, int at, String text) =>
      editor.replaceText(
        at,
        0,
        text,
        selection: TextSelection.collapsed(offset: at + text.length),
      );

  test('a text comes back as it went in', () {
    for (final paragraphs in [
      [SlideParagraph(0, const [])],
      [plain('a'), SlideParagraph(2, const []), plain('b', 8)],
      [
        SlideParagraph(1, const [
          WordText('a', bold: true),
          WordKept(0, kind: 'line_break', text: '\n'),
          WordText('b', italic: true),
          WordKept(1, kind: 'field', text: '7'),
        ]),
      ],
    ]) {
      expect(says(editor(paragraphs)), paragraphs);
    }
  });

  test('Enter goes on at the same level, on an empty line too', () {
    final text = editor([plain('ab', 1)]);
    type(text, 1, '\n');
    expect(says(text), [plain('a', 1), plain('b', 1)]);
    type(text, 3, '\n');
    type(text, 4, '\n');
    expect([for (final one in says(text)) one.level], [1, 1, 1, 1]);
  });

  test('a paragraph is moved in and out, within what a slide has', () {
    final text = editor([plain('a')])
      ..updateSelection(const TextSelection.collapsed(offset: 0));
    expect((text.canOutdent, text.canIndent), (false, true));
    for (var level = 0; level < 8; level++) {
      text.indent(1);
    }
    expect(says(text), [plain('a', 8)]);
    expect((text.canOutdent, text.canIndent), (true, false));
    text.indent(1);
    expect(text.level, 8);
    text.indent(-8);
    expect(says(text), [plain('a')]);
  });

  test('takes only the formats a slide is saved with', () {
    final text = editor([plain('ab')])
      ..updateSelection(const TextSelection(baseOffset: 0, extentOffset: 1))
      ..toggle(ParchmentAttribute.bold)
      ..toggle(ParchmentAttribute.underline)
      ..toggle(ParchmentAttribute.ul)
      ..toggle(ParchmentAttribute.h1);
    expect(says(text), [
      SlideParagraph(0, const [WordText('a', bold: true), WordText('b')]),
    ]);
    expect(text.document.toDelta().last.attributes, isNull);
  });
}
