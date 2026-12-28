import 'package:bookserver/data/word_document.dart';
import 'package:bookserver/data/word_table_edits.dart';
import 'package:bookserver/ui/reports/word_table.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const styles = WordStyles([
    WordStyle(
      id: 'Normal',
      name: 'Normal',
      isDefault: true,
      align: WordAlign.right,
      look: WordLook(halfPoints: 22),
    ),
  ]);

  WordCell cell(int number, String text, {int columns = 1, int rows = 1}) =>
      WordCell(
        number: number,
        columns: columns,
        rows: rows,
        blocks: [
          WordParagraph(spans: [WordText(text)]),
        ],
      );

  Future<void> draw(
    WidgetTester tester,
    WordTable table, {
    double width = 600,
  }) => tester.pumpWidget(
    MaterialApp(
      theme: lightTheme,
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            child: WordTableView(
              table: table,
              styles: styles,
              selected: ValueNotifier(null),
              onTap: (_, {required isMore}) {},
            ),
          ),
        ),
      ),
    ),
  );

  Rect box(WidgetTester tester, String text) => tester.getRect(
    find
        .ancestor(
          of: find.text(text, findRichText: true),
          matching: find.byType(GestureDetector),
        )
        .first,
  );

  testWidgets('merged cells cover their columns and rows', (tester) async {
    await draw(
      tester,
      WordTable(
        number: 0,
        // 100, 200 and 100 pixels.
        columns: const [1500, 3000, 1500],
        rows: [
          WordRow(
            number: 0,
            cells: [cell(0, 'wide', columns: 2), cell(1, 'c')],
          ),
          WordRow(
            number: 1,
            cells: [
              cell(2, 'tall and so long that it needs lines', rows: 2),
              cell(3, 'e'),
              cell(4, 'f'),
            ],
          ),
          WordRow(number: 2, cells: [cell(5, 'g'), cell(6, 'h')]),
        ],
      ),
    );
    final wide = box(tester, 'wide');
    final tall = box(tester, 'tall and so long that it needs lines');
    final (e, g, h) = (box(tester, 'e'), box(tester, 'g'), box(tester, 'h'));
    expect(wide.width, closeTo(300, 0.1));
    expect(box(tester, 'c').left, closeTo(wide.right, 0.1));
    expect(tall.width, closeTo(100, 0.1));
    expect(e.left, closeTo(tall.right, 0.1));
    expect(g.top, closeTo(e.bottom, 0.1));
    expect(tall.bottom, closeTo(g.bottom, 0.1), reason: 'the last row grows');
    expect(h.height, g.height);
    expect(g.height, greaterThan(e.height));
    expect(
      tester.widget<RichText>(find.text('e', findRichText: true)).textAlign,
      TextAlign.right,
      reason: "the style's",
    );
  });

  testWidgets('a wide table is squeezed, a very wide one scrolls', (
    tester,
  ) async {
    WordTable of(int columns) =>
        newTable(rows: 1, columns: columns, wide: 9000 * columns);
    final scroll = find.descendant(
      of: find.byType(WordTableView),
      matching: find.byType(Scrollable),
    );
    double beyond() =>
        tester.state<ScrollableState>(scroll).position.maxScrollExtent;
    await draw(tester, of(4), width: 300);
    expect(beyond(), 0);
    await draw(tester, of(12), width: 300);
    expect(beyond(), 12 * 64 - 300);
  });

  testWidgets('lists in a cell are numbered, each level by itself', (
    tester,
  ) async {
    WordParagraph item(String text, int level, {bool numbered = true}) =>
        WordParagraph(
          list: (numbered: numbered, level: level),
          spans: [WordText(text)],
        );
    await draw(
      tester,
      WordTable(
        number: 0,
        columns: const [6000],
        rows: [
          WordRow(
            number: 0,
            cells: [
              WordCell(
                number: 0,
                blocks: [
                  item('a', 0),
                  item('b', 1),
                  item('c', 0),
                  item('d', 1),
                  const WordParagraph(),
                  item('e', 0),
                  item('f', 0, numbered: false),
                ],
              ),
            ],
          ),
        ],
      ),
    );
    final marks = tester
        .widgetList<Text>(find.byType(Text))
        .map((text) => text.data)
        .nonNulls
        .toList();
    expect(marks, ['1.', '1.', '2.', '1.', '1.', '•']);
  });
}
