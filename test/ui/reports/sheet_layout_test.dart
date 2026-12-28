import 'package:bookserver/data/workbook.dart';
import 'package:bookserver/data/workbook_edits.dart';
import 'package:bookserver/ui/reports/office_colors.dart';
import 'package:bookserver/ui/reports/sheet_layout.dart';
import 'package:bookserver/ui/reports/sheet_selection.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const a1 = (row: 1, column: 1);

  test('columns are named as in Excel', () {
    expect(
      [
        for (final column in [1, 26, 27, 702, 703, 16384]) columnName(column),
      ],
      ['A', 'Z', 'AA', 'ZZ', 'AAA', 'XFD'],
    );
    final area = Area.parse('B2:AA10');
    expect(
      (area.first, area.last),
      ((row: 2, column: 2), (row: 10, column: 27)),
    );
    expect(() => Area.parse('2B'), throwsFormatException);
  });

  test('hidden rows and columns are left out and stepped over', () {
    final layout = SheetLayout(
      const Sheet(
        number: 0,
        cells: {(row: 9, column: 3): SheetCell()},
        rows: [
          (row: 2, height: null, hidden: true),
          (row: 3, height: 30, hidden: false),
        ],
        columns: [(first: 2, last: 3, width: null, hidden: true)],
      ),
    );
    expect(layout.rows.numbers.take(3), [1, 3, 4]);
    expect(layout.rows.numbers.last, 109);
    expect(layout.rows.size(1), 2 * layout.rows.size(0));
    expect(layout.columns.numbers.take(2), [1, 4]);
    expect(layout.step(a1, down: 1), (row: 3, column: 1));
    expect(layout.step(a1, right: 1), (row: 1, column: 4));
    expect(layout.step(a1, down: -1, right: 0), a1);
    expect(layout.step((row: 3, column: 4), down: -1), (row: 1, column: 4));
  });

  test('a merged area is one step wide', () {
    final layout = SheetLayout(Sheet(number: 0, merged: [Area.parse('B2:C3')]));
    expect(layout.rootOf((row: 3, column: 3)), (row: 2, column: 2));
    expect(layout.step((row: 2, column: 2), right: 1), (row: 2, column: 4));
    expect(layout.step((row: 2, column: 2), down: 1), (row: 4, column: 2));
    expect(layout.step((row: 3, column: 4), right: -1), (row: 2, column: 2));
  });

  test('rows stay in place only while they leave room to scroll', () {
    final layout = SheetLayout(const Sheet(number: 0, frozenRows: 5));
    expect(layout.frozenIn(800, 600), (rows: 5, columns: 0));
    expect(layout.frozenIn(800, 200), (rows: 0, columns: 0));
  });

  test('the last row and column are Excel\'s', () {
    final layout = SheetLayout(
      const Sheet(number: 0, cells: {lastPlace: SheetCell()}),
    );
    expect(layout.rows.numbers.last, 1048576);
    expect(layout.step(lastPlace, down: 1, right: 1), lastPlace);
  });

  test('a colour that cannot be read gives way', () {
    const dark = Color(0xFF101010);
    expect(readableOn(Colors.white, wanted: Colors.black), Colors.black);
    expect(
      readableOn(dark, wanted: Colors.black, usual: Colors.white70),
      Colors.white70,
    );
    expect(readableOn(Colors.yellow), Colors.black);
    expect(readableOn(dark, wanted: Colors.black), Colors.white);
  });

  test('a row fits larger and wrapped texts unless it has a height', () {
    SheetCell cell(String text, CellLook look) =>
        SheetCell(value: TextCell(text), shown: text, look: look);
    final long = 'word ' * 20;
    final sheet = Sheet(
      number: 0,
      rows: const [(row: 5, height: 15, hidden: false)],
      merged: [Area.parse('A6:B6')],
      cells: {
        a1: cell(long, const CellLook()),
        (row: 2, column: 1): cell(long, const CellLook(wrap: true)),
        (row: 3, column: 1): cell('x', const CellLook(size: 22)),
        (row: 4, column: 1): cell('x\ny', const CellLook(wrap: true)),
        (row: 5, column: 1): cell(long, const CellLook(wrap: true)),
        (row: 6, column: 1): cell(long, const CellLook(wrap: true)),
        (row: 7, column: 1): cell('x' * 30000, const CellLook(wrap: true)),
      },
    );
    double size(int row, [WorkbookEdits? edits]) {
      final layout = SheetLayout(sheet, edits: edits);
      return layout.rows.size(layout.rows.indexFrom(row));
    }

    expect(size(1), 28);
    expect(size(2), greaterThan(28 * 9));
    expect(size(3), 56);
    expect(size(4), 56);
    expect((size(5), size(6)), (28, 28));
    expect(size(7), closeTo(409.5 * 28 / 15, 0.01), reason: "Excel's most");

    final edits = WorkbookEdits(sheet)
      ..changeAll(
        a1,
        sizes: {
          (line: SheetLines.columns, number: 1): 100,
          (line: SheetLines.rows, number: 1): 30,
        },
      );
    expect(size(1, edits), 56);
    expect(size(2, edits), 28, reason: 'it fits a wider column in one line');
  });

  test('sizes on the screen come back as the file has them', () {
    final layout = SheetLayout(const Sheet(number: 0), scale: 1.5);
    expect(layout.charactersIn(layout.widthOf(12)), closeTo(12, 0.001));
    expect(layout.pointsIn(layout.heightOf(30)), closeTo(30, 0.001));
    final line = SheetLine([1, 2, 5], (_) => 10);
    expect(
      [
        for (final at in [-5.0, 0.0, 9.9, 10.0, 29.0, 500.0]) line.indexAt(at),
      ],
      [0, 0, 0, 1, 2, 2],
    );
  });

  test('a selection never cuts through a merged area', () {
    final merged = [Area.parse('B2:C3'), Area.parse('C4:D4')];
    SheetSelection select(
      Place from,
      Place to, [
      SelectionKind kind = SelectionKind.cells,
    ]) => SheetSelection(from, extent: to, kind: kind, merged: merged);
    Place at(int row, int column) => (row: row, column: column);

    expect(select(at(3, 1), at(3, 2)).area, Area.parse('A2:C3'));
    expect(select(at(4, 4), at(3, 4)).area, Area.parse('B2:D4'));
    expect(select(at(5, 5), a1).area, Area.parse('A1:E5'));
    expect(select(at(5, 5), a1).active, at(5, 5));

    final rows = select(at(6, 1), at(5, 1), SelectionKind.rows);
    expect((rows.hasRow(5), rows.hasRow(7)), (true, false));
    expect(rows.hasColumn(1), isFalse);
    expect(rows.within(at(9, 4)), Area.parse('A5:D6'));
    final columns = select(at(1, 7), at(1, 7), SelectionKind.columns);
    expect(columns.within(at(9, 4)), Area.parse('G1:G9'));
    final all = select(a1, a1, SelectionKind.all);
    expect(all.within(at(9, 4)), Area.parse('A1:D9'));
  });
}
