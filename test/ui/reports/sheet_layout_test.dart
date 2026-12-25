import 'package:bookserver/data/workbook.dart';
import 'package:bookserver/ui/reports/sheet_grid.dart';
import 'package:bookserver/ui/reports/sheet_layout.dart';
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
}
