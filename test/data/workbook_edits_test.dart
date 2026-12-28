import 'package:bookserver/data/workbook.dart';
import 'package:bookserver/data/workbook_edits.dart';
import 'package:bookserver/ui/reports/sheet_borders.dart';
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
  void dress(Place place, CellLook Function(CellLook) change) {
    final now = edits.contentAt(place);
    edits.change(place, now.copyWith(look: change(now.look)));
  }

  List<Map<String, Object?>> sent() => [
    for (final change in edits.send().cells) change.toJson(),
  ];

  test('a cell changed several times is sent once, with what changed', () {
    type(a1, 'x');
    type(a1, 'y');
    dress(b1, (look) => look.copyWith(bold: true));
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
    dress(a1, (look) => look.copyWith(italic: true));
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
    edits.send();
    expect(edits.canUndo, isFalse);
    type(a1, 'later');
    edits.saved(sheet(0, {a1: const TextCell('x'), b1: const TextCell('z')}));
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
    edits.send();
    edits.change(a1, const CellContent(NumberCell(1)));
    expect(edits.isEmpty, isTrue);
    edits.saved(sheet(0, {a1: const TextCell('x')}));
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
    edits
      ..send()
      ..saved(sheet(1));
    expect(edits.isEmpty, isTrue);
    edits.sheet = sheet(0, {a1: const TextCell('x')});
    type(a1, 'y');
    edits.undo();
    expect(edits.isEmpty, isTrue);
  });

  Place at(int row, int column) => (row: row, column: column);

  test('only what of a look changed is sent', () {
    const line = (width: LineWidth.thin, color: 0xFFFF0000);
    const old = CellLook(
      size: 20,
      color: 0xFF0000FF,
      align: CellAlign.left,
      borders: (left: line, right: null, top: null, bottom: line),
    );
    expect(old.changesFrom(old, 11), isEmpty);
    final plain = old.copyWith(
      size: () => null,
      color: () => null,
      align: () => null,
      borders: (left: line, right: line, top: null, bottom: null),
    );
    expect(plain.changesFrom(old, 11), {
      'size': 11.0,
      'color': 'none',
      'align': 'auto',
      'borders': {'right': 'thin', 'bottom': 'none'},
    });
    final other = const CellLook()
        .copyWith(
          underline: true,
          strikethrough: true,
          fill: () => 0xFF000080,
          vertical: CellVertical.top,
          wrap: true,
        )
        .withNumbers((
          kind: NumberKind.currency,
          decimals: 1,
          currency: Currency.pound,
        ));
    expect(other.changesFrom(const CellLook(), 11), {
      'underline': true,
      'strikethrough': true,
      'fill': '#000080',
      'vertical': 'top',
      'wrap': true,
      'number_format': {'kind': 'currency', 'decimals': 1, 'currency': 'pound'},
    });
  });

  test('a change to many cells is one step', () {
    final area = Area.parse('A1:C3');
    expect(
      edits.changeAll(
        a1,
        cells: {
          for (final place in area.places)
            place: edits
                .contentAt(place)
                .copyWith(look: const CellLook(bold: true)),
        },
      ),
      isTrue,
    );
    expect(sent(), hasLength(9));
    edits.notSaved();
    edits.undo();
    expect((edits.isEmpty, edits.canUndo), (true, false));
    edits.redo();
    expect(edits.contentAt(at(3, 3)).look.bold, isTrue);
  });

  test('no more is changed than a save takes', () {
    Map<Place, CellContent> cells(int from, int to) => {
      for (var row = from; row <= to; row++)
        at(row, 5): const CellContent(TextCell('x')),
    };
    expect(edits.changeAll(a1, cells: cells(1, 9999)), isTrue);
    expect(edits.changeAll(a1, cells: cells(9999, 10001)), isFalse);
    expect(edits.contentAt(at(10000, 5)).value, const EmptyCell());
    expect(edits.changeAll(a1, cells: cells(5000, 10000)), isTrue);
    expect(sent(), hasLength(WorkbookEdits.most));
  });

  test('sizes are sent with neighbours in one, and come back with undo', () {
    LineKey column(int number) => (line: SheetLines.columns, number: number);
    LineKey row(int number) => (line: SheetLines.rows, number: number);
    edits.sheet = const Sheet(
      number: 0,
      columns: [(first: 2, last: 4, width: 20, hidden: false)],
      rows: [(row: 7, height: 30, hidden: false)],
    );
    edits
      ..changeAll(
        a1,
        sizes: {column(4): 12, column(3): 12, column(2): 20, row(7): null},
      )
      ..changeAll(a1, sizes: {column(6): 12, column(5): 9});
    expect(edits.send().toJson(), {
      'changes': <Object?>[],
      'sizes': [
        {'sheet': 0, 'line': 'rows', 'first': 7, 'last': 7, 'size': null},
        {'sheet': 0, 'line': 'columns', 'first': 3, 'last': 4, 'size': 12.0},
        {'sheet': 0, 'line': 'columns', 'first': 5, 'last': 5, 'size': 9.0},
        {'sheet': 0, 'line': 'columns', 'first': 6, 'last': 6, 'size': 12.0},
      ],
    });
    edits.saved(
      const Sheet(
        number: 0,
        columns: [
          (first: 2, last: 2, width: 20, hidden: false),
          (first: 3, last: 4, width: 12, hidden: false),
          (first: 5, last: 5, width: 9, hidden: false),
          (first: 6, last: 6, width: 12, hidden: false),
        ],
      ),
    );
    expect(edits.isEmpty, isTrue);
    edits.changeAll(a1, sizes: {column(3): 50});
    expect(edits.sizes, {column(3): 50.0});
    edits.undo();
    expect(edits.sizes, isEmpty);
  });

  test('merged areas are sent as what is merged and what is split', () {
    final (one, two) = (Area.parse('A1:B1'), Area.parse('C1:C2'));
    edits.sheet = Sheet(number: 0, merged: [one]);
    expect(edits.mergedAt(b1), one);
    edits.changeAll(a1, merged: [two]);
    expect((edits.mergedAt(b1), edits.mergedAt(at(2, 3))), (null, two));
    expect(edits.changesValues, isFalse);
    expect(edits.send().toJson()['merges'], [
      {
        'sheet': 0,
        'merge': ['C1:C2'],
        'split': ['A1:B1'],
      },
    ]);
    edits.notSaved();
    edits.changeAll(a1, merged: [one]);
    expect(edits.isEmpty, isTrue);
  });

  group('borders', () {
    const thin = (width: LineWidth.thin, color: null);
    const thick = (width: LineWidth.thick, color: null);
    void draw(String area, BorderChoice choice, [LineWidth? width]) =>
        edits.changeAll(
          a1,
          cells: bordered(
            edits,
            Area.parse(area),
            choice,
            width ?? LineWidth.thin,
          ),
        );
    CellBorders of(int row, int column) =>
        edits.contentAt(at(row, column)).look.borders;

    test('go around an area, between its cells, or under it', () {
      draw('B2:C3', BorderChoice.outline);
      expect(of(2, 2), (left: thin, right: null, top: thin, bottom: null));
      expect(of(3, 3), (left: null, right: thin, top: null, bottom: thin));
      draw('B2:C3', BorderChoice.bottom, LineWidth.thick);
      expect(of(3, 2), (left: thin, right: null, top: null, bottom: thick));
      expect(of(2, 2), (left: thin, right: null, top: thin, bottom: null));
      draw('B2:C3', BorderChoice.all);
      expect(of(3, 2), (left: thin, right: thin, top: thin, bottom: thin));
    });

    test('a line that goes is taken from the cell beside it too', () {
      draw('B2:B2', BorderChoice.all);
      draw('C2:C2', BorderChoice.none);
      expect(of(2, 2), (left: thin, right: null, top: thin, bottom: thin));
      draw('B3:B3', BorderChoice.outline, LineWidth.thick);
      expect(of(2, 2).bottom, isNull);
      expect(
        linesAround(edits, Area.parse('B2')).bottom,
        thick,
        reason: 'the one below has it',
      );
      expect(edits.contentAt(at(5, 5)), const CellContent(EmptyCell()));
    });

    test(
      'a merged area has none within, and its frame comes from all of it',
      () {
        final area = Area.parse('B2:C3');
        edits.changeAll(a1, merged: [area]);
        draw('A1:C3', BorderChoice.all);
        expect(of(2, 2), (left: thin, right: null, top: thin, bottom: null));
        expect(of(3, 3), (left: null, right: thin, top: null, bottom: thin));
        const all = (left: thin, right: thin, top: thin, bottom: thin);
        expect(linesAround(edits, area), all);
      },
    );

    test('keep their colour, and leave a pivot table beside them alone', () {
      const red = (width: LineWidth.thin, color: 0xFFFF0000);
      const look = CellLook(
        borders: (left: red, right: red, top: null, bottom: null),
      );
      edits.sheet = Sheet(
        number: 0,
        locked: [(Area.parse('A1:A9'), CellLock.pivot)],
        cells: const {
          a1: SheetCell(look: look),
          b1: SheetCell(look: look),
        },
      );
      draw('B1:B1', BorderChoice.outline, LineWidth.thick);
      expect(of(1, 2).left, (width: LineWidth.thick, color: 0xFFFF0000));
      expect(of(1, 1), look.borders);
    });
  });

  group('results', () {
    const c1 = (row: 1, column: 3);
    CellResult result(String shown) =>
        (shown: shown, numeric: true, outdated: false);
    ShownResult shown(
      String shown, {
      bool numeric = true,
      bool waits = false,
      bool isOld = false,
    }) => (shown: shown, numeric: numeric, waits: waits, isOld: isOld);

    setUp(
      () => edits = WorkbookEdits(
        const Sheet(
          number: 0,
          cells: {
            a1: SheetCell(value: NumberCell(1), shown: '1', numeric: true),
            c1: SheetCell(value: FormulaCell('A1'), shown: '1', numeric: true),
          },
        ),
      ),
    );

    test('are needed for values and number formats alone', () {
      expect(edits.needsResults, isFalse);
      final before = edits.state;
      dress(a1, (look) => look.copyWith(bold: true));
      expect((edits.needsResults, edits.state), (false, before));
      type(a1, 'x');
      expect(edits.needsResults, isTrue);
      expect(edits.state, isNot(before));
    });

    test('are not needed where there is no formula', () {
      edits.sheet = sheet(1);
      type(a1, 'x');
      expect(edits.needsResults, isFalse);
    });

    test('replace the old ones, stay greyed while new ones come', () {
      type(a1, 'x');
      expect(edits.resultAt(c1), shown('1', isOld: true));
      edits.takeResults(edits.state, {c1: result('x')});
      expect(edits.resultAt(c1), shown('x'));
      type(a1, 'y');
      expect(edits.resultAt(c1), shown('x', isOld: true));
      edits.change(c1, const CellContent(FormulaCell('A1&1')));
      expect(
        edits.resultAt(c1),
        shown('', numeric: false, waits: true, isOld: true),
      );
    });

    test('of an older state are thrown away', () {
      type(a1, 'x');
      final asked = edits.state;
      type(a1, 'y');
      edits.takeResults(asked, {c1: result('x')});
      expect(edits.resultAt(c1), shown('1', isOld: true));
    });

    test('go with undo, a save and another sheet', () {
      void calculate() {
        type(a1, 'x');
        edits.takeResults(edits.state, {c1: result('x')});
        expect(edits.resultAt(c1), shown('x'));
      }

      calculate();
      expect(edits.isNotEmpty, isTrue);
      edits.undo();
      expect(edits.resultAt(c1), shown('1'));

      calculate();
      final file = edits.sheet;
      edits.sheet = sheet(1, {c1: const FormulaCell('A1')});
      expect(edits.resultAt(c1).shown, '');
      edits.sheet = file;
      expect(edits.resultAt(c1), shown('1', isOld: true));

      edits.takeResults(edits.state, {c1: result('x')});
      edits.send();
      edits.saved(
        const Sheet(
          number: 0,
          cells: {
            a1: SheetCell(value: TextCell('x'), shown: 'x'),
            c1: SheetCell(value: FormulaCell('A1'), shown: 'saved'),
          },
        ),
      );
      expect(edits.resultAt(c1), shown('saved', numeric: false));
    });
  });
}
