import 'package:bookserver/data/workbook.dart';
import 'package:bookserver/data/workbook_edits.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const a1 = (row: 1, column: 1);
  const b1 = (row: 1, column: 2);

  Sheet sheet(int number, [Map<Place, CellValue> values = const {}]) => Sheet(
    number: number,
    cells: {
      for (final MapEntry(key: place, :value) in values.entries)
        place: SheetCell(value: value),
    },
  );

  late WorkbookEdits edits;
  setUp(() => edits = WorkbookEdits(sheet(0, {a1: const NumberCell(1)})));

  void type(Place place, String text) => edits.change(
    place,
    edits.contentAt(place).copyWith(value: TextCell(text)),
  );
  List<Map<String, Object?>> sent() => [
    for (final change in edits.send()) change.toJson(),
  ];

  test('a cell changed several times is sent once, with what changed', () {
    type(a1, 'x');
    type(a1, 'y');
    edits.change(b1, edits.contentAt(b1).copyWith(bold: true));
    expect(sent(), [
      {
        'sheet': 0,
        'cell': 'A1',
        'value': {'type': 'text', 'text': 'y'},
      },
      {'sheet': 0, 'cell': 'B1', 'bold': true},
    ]);
  });

  test('a look alone leaves the results as they are', () {
    edits.change(a1, edits.contentAt(a1).copyWith(italic: true));
    expect((edits.isEmpty, edits.changesValues), (false, false));
    type(b1, 'x');
    expect(edits.changesValues, isTrue);
    expect((edits.changedAt(a1), edits.changedAt(b1)), (false, true));
  });

  test('undo and redo walk over the sheets', () {
    type(a1, 'x');
    edits.sheet = sheet(2);
    type(b1, 'y');
    expect(edits.undo(), (sheet: 2, place: b1));
    expect(edits.undo(), (sheet: 0, place: a1));
    expect((edits.isEmpty, edits.canUndo), (true, false));
    expect(edits.undo(), isNull);

    expect(edits.redo(), (sheet: 0, place: a1));
    expect(edits.canRedo, isTrue);
    type(a1, 'other');
    expect(edits.canRedo, isFalse);
    expect(sent(), hasLength(2));
  });

  test('changing a cell back leaves nothing to save', () {
    type(a1, 'x');
    edits.change(a1, const CellContent(NumberCell(1)));
    expect(edits.isEmpty, isTrue);
    edits.change(a1, const CellContent(NumberCell(1)));
    expect(edits.undo(), isNotNull);
    expect(edits.contentAt(a1).value, const TextCell('x'));
  });

  test('what changed during a save stays unsaved', () {
    type(a1, 'x');
    type(b1, 'z');
    final changes = edits.send();
    expect(edits.canUndo, isFalse);
    type(a1, 'later');
    edits.saved(
      changes,
      sheet(0, {a1: const TextCell('x'), b1: const TextCell('z')}),
    );
    expect(sent(), [
      {
        'sheet': 0,
        'cell': 'A1',
        'value': {'type': 'text', 'text': 'later'},
      },
    ]);
    edits.notSaved();
    // Only what was made since can be undone.
    expect(edits.undo(), (sheet: 0, place: a1));
    expect(edits.contentAt(a1).value, const TextCell('x'));
    expect((edits.isEmpty, edits.canUndo), (true, false));
  });

  test('a cell changed back during a save has to be saved again', () {
    type(a1, 'x');
    final changes = edits.send();
    edits.change(a1, const CellContent(NumberCell(1)));
    expect(edits.isEmpty, isTrue);
    edits.saved(changes, sheet(0, {a1: const TextCell('x')}));
    expect(edits.isEmpty, isFalse);
    expect(edits.contentAt(a1).value, const NumberCell(1));
  });

  test('a failed save keeps everything', () {
    type(a1, 'x');
    edits
      ..send()
      ..notSaved();
    expect(edits.canUndo, isTrue);
    expect(sent(), hasLength(1));
  });

  test('a save puts the changes of other sheets away too', () {
    type(a1, 'x');
    edits.sheet = sheet(1);
    edits.saved(edits.send(), sheet(1));
    expect(edits.isEmpty, isTrue);
    edits.sheet = sheet(0, {a1: const TextCell('x')});
    type(a1, 'y');
    edits.undo();
    expect(edits.isEmpty, isTrue);
  });
}
