import 'package:bookserver/data/sheet_rules.dart';
import 'package:bookserver/data/workbook.dart';
import 'package:bookserver/data/workbook_edits.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const a1 = (row: 1, column: 1);
  const a2 = (row: 2, column: 1);
  const b9 = (row: 9, column: 2);
  const red = 0xFFFF0000;
  const green = 0xFF00FF00;

  Map<String, Object?> rule(
    int id, {
    Map<String, Object?>? test = const {'type': 'unique'},
    Map<String, Object?> look = const {},
    Map<String, Object?> more = const {},
  }) => {
    'id': id,
    'areas': ['A1:B9'],
    'test': test,
    'stop': false,
    'look': look,
    ...more,
  };

  /// A1 holds a number the rules [hits] are true of, A2 one that none is, and no other cell anything.
  Sheet sheet(
    List<Map<String, Object?>> rules, {
    List<int> hits = const [],
    List<List<Object>> scales = const [],
    int number = 0,
  }) => Sheet.fromJson({
    'sheet': number,
    'columns': <Object?>[],
    'rows': <Object?>[],
    'merged': <Object?>[],
    'locked': <Object?>[],
    'looks': [
      {'italic': true, 'fill': '#0000ff'},
    ],
    'rules': rules,
    'cells': [
      {
        'cell': 'A1',
        'look': 0,
        'value': {'type': 'number', 'number': 1},
        'rules': hits,
        'scales': scales,
      },
      {
        'cell': 'A2',
        'look': 0,
        'value': {'type': 'number', 'number': 2},
      },
    ],
  });

  RuleContent content(RuleTest test, [RuleLook look = const RuleLook()]) =>
      RuleContent(areas: [Area.parse('A1:B9')], test: test, look: look);
  const unique = RepeatTest(unique: true);
  const duplicate = RepeatTest(unique: false);
  SheetRule added(RuleTest test) => SheetRule(id: null, content: content(test));

  group('rules are read', () {
    test('of every kind, and written as they were', () {
      for (final test in [
        {
          'type': 'compare',
          'operator': 'not_between',
          'value': {'type': 'date', 'date': '2026-12-24'},
          'to': {'type': 'date', 'date': '2026-12-26'},
        },
        {'type': 'text', 'part': 'not_contains', 'text': 'a'},
        {'type': 'duplicate'},
        {'type': 'unique'},
        {'type': 'top', 'count': 3, 'percent': true, 'lowest': false},
        {
          'type': 'scale',
          'points': [
            {'at': 'lowest', 'color': '#ff0000'},
            {'at': 'percentile', 'value': 50.0, 'color': '#00ff00'},
          ],
        },
      ]) {
        expect(RuleTest.fromJson(test)!.toJson(), test);
      }
    });

    test('but one of a kind this app lacks is only listed', () {
      for (final test in [
        null,
        {'type': 'newer'},
        {'type': 'text', 'part': 'newer', 'text': 'a'},
        {
          'type': 'scale',
          'points': [
            {'at': 'newer', 'color': '#ff0000'},
          ],
        },
      ]) {
        final read = SheetRule.fromJson(rule(4, test: test));
        expect((read.content, read.hidden), (null, RuleHidden.unknown));
        expect(read.cells, 'A1:B9');
      }
    });
  });

  group('a cell looks', () {
    test('as the first rule says that says something, else as its own', () {
      final edits = WorkbookEdits(
        sheet(
          [
            rule(2, look: {'bold': true}),
            rule(0, look: {'bold': false, 'fill': '#ff0000'}),
            rule(1, look: {'fill': '#00ff00', 'color': '#00ff00'}),
          ],
          hits: [0, 1, 2],
        ),
      );
      final (:look, :isFilled) = edits.ruledAt(a1);
      expect((look.bold, look.italic), (true, true));
      expect((look.fill, look.color, isFilled), (red, green, true));
      expect(edits.contentAt(a1).look.fill, 0xFF0000FF, reason: 'its own');
      expect(edits.ruledAt(a2).look, edits.contentAt(a2).look);
    });

    test('as no rule below one that stops says', () {
      final edits = WorkbookEdits(
        sheet(
          [
            rule(0, look: {'bold': true}, more: {'stop': true}),
            rule(1, look: {'fill': '#ff0000'}),
          ],
          hits: [0, 1],
        ),
      );
      final look = edits.ruledAt(a1).look;
      expect((look.bold, look.fill), (true, 0xFF0000FF));
    });

    test('as a scale colours it, unless a rule above fills it', () {
      final rules = [
        rule(0, look: {'fill': '#ff0000'}),
        rule(
          1,
          test: {
            'type': 'scale',
            'points': [
              {'at': 'lowest', 'color': '#ffffff'},
              {'at': 'highest', 'color': '#ff0000'},
            ],
          },
        ),
      ];
      final scales = [
        [1, '#00ff00'],
      ];
      int? fill(Sheet sheet) => WorkbookEdits(sheet).ruledAt(a1).look.fill;
      expect(fill(sheet(rules, scales: scales)), green);
      expect(fill(sheet(rules, scales: scales, hits: [0])), red);
    });

    test('empty, as the rules that fit empty cells say in their areas', () {
      final edits = WorkbookEdits(
        sheet([
          rule(0, look: {'fill': '#ff0000'}, more: {'fits_empty': true}),
          rule(1, look: {'bold': true}),
        ]),
      );
      final look = edits.ruledAt(b9).look;
      expect((look.fill, look.bold), (red, false));
      expect(edits.ruledAt((row: 10, column: 2)).look.fill, isNull);
      expect(edits.ruledAt(a2).look.fill, 0xFF0000FF, reason: 'not empty');
    });
  });

  group('a changed list', () {
    late WorkbookEdits edits;
    setUp(
      () => edits = WorkbookEdits(
        sheet(
          [
            rule(0, look: {'fill': '#ff0000'}),
            rule(1, look: {'fill': '#00ff00'}),
            rule(2, test: null),
          ],
          hits: [0, 1],
        ),
      ),
    );
    int? fill() => edits.ruledAt(a1).look.fill;
    void put(List<SheetRule> rules) => edits.changeAll(a1, rules: rules);

    /// The ids sent, those of rules that changed with a `*`.
    List<String> sent() => [
      for (final (:sheet, :rules) in edits.send().rules)
        '$sheet: ${rules.map((it) => '${it.id}${it.changed == null ? '' : '*'}').join(' ')}',
    ];

    test('shows a new order and a deletion at once, and undoes them', () {
      final [first, second, other] = edits.rules;
      put([second, first, other]);
      expect(fill(), green);
      put([first, other]);
      expect(fill(), red);
      edits
        ..undo()
        ..undo();
      expect((fill(), edits.isEmpty), (red, true));
      edits.redo();
      expect(sent(), ['0: 1 0 2']);
    });

    test('shows a new look at once, but another test once saved', () {
      final [first, second, other] = edits.rules;
      final blue = first.withContent(
        content(unique, const RuleLook(fill: 0xFF0000AA)),
      );
      put([blue, second, other]);
      expect((fill(), edits.waits(blue)), (0xFF0000AA, false));
      final asks = first.withContent(content(duplicate));
      put([added(unique), asks, second, other]);
      expect(fill(), green, reason: 'nobody knows yet');
      expect(edits.rules.map(edits.waits), [true, true, false, false]);
      expect(sent(), ['0: null* 0* 1 2']);
    });

    test('takes on the ids of the file, also for what was changed since', () {
      final [first, second, other] = edits.rules;
      put([added(duplicate), first, other]);
      expect(sent(), hasLength(1));
      // While it is saved: the new one goes last, and one more comes.
      put([added(unique), first, other, edits.rules.first]);
      final saved = sheet([
        rule(7, test: {'type': 'duplicate'}),
        rule(5, look: {'fill': '#ff0000'}),
        rule(6, test: null),
      ]);
      edits.saved(saved);
      expect(edits.rules.map((rule) => rule.id), [null, 5, 6, 7]);
      edits.undo();
      expect(edits.rules, saved.rules);
      expect(edits.isEmpty, isTrue, reason: 'as in the file');
      expect(edits.canUndo, isFalse);
      expect(second.id, 1);
    });

    test('of another sheet is as that sheet has it once saved', () {
      final [first, second, other] = edits.rules;
      put([second, first, other]);
      edits.sheet = sheet([], number: 2);
      expect(sent(), hasLength(1));
      edits.saved(sheet([], number: 2));
      expect(edits.isEmpty, isTrue);
      edits.sheet = sheet([rule(9), rule(8)]);
      put([edits.rules.last, edits.rules.first]);
      put([edits.rules.last, edits.rules.first]);
      expect(edits.isEmpty, isTrue);
    });
  });
}
