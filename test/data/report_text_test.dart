import 'dart:math';

import 'package:bookserver/data/report_text.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  List<ReportLine> lines(Map<String, String> byId) => [
    for (final MapEntry(:key, :value) in byId.entries) ReportLine(key, value),
  ];

  /// [text]'s lines, the new ones named n1, n2 and so on.
  List<ReportLine> read(String text, List<ReportLine> known) {
    var made = 0;
    return linesOf(text, known, newId: () => 'n${++made}');
  }

  final abc = lines({'a': 'one', 'b': 'two', 'c': 'three'});

  group('a text as lines', () {
    test('an unchanged text keeps every id, blank lines included', () {
      final known = lines({'a': '', 'b': 'x', 'c': '', 'd': ''});
      expect(read('\nx\n\n', known), known);
    });

    test('a changed line keeps its id, a new one gets its own', () {
      expect(
        read('one\nTWO\nthree\nfour', abc),
        lines({'a': 'one', 'b': 'TWO', 'c': 'three', 'n1': 'four'}),
      );
    });

    test('a line put between others leaves theirs alone', () {
      expect(
        read('zero\none\ntwo\nnew\nthree', abc),
        lines({
          'n1': 'zero',
          'a': 'one',
          'b': 'two',
          'n2': 'new',
          'c': 'three',
        }),
      );
    });

    test('a removed line is gone, the ones around it stay', () {
      expect(read('one\nthree', abc), lines({'a': 'one', 'c': 'three'}));
    });

    test('an empty report and an empty text have no lines', () {
      expect(read('', const []), isEmpty);
      expect(textOf(const []), '');
    });

    test('a long text replaced as a whole is paired by place', () {
      final known = [for (var i = 0; i < 3000; i++) ReportLine('$i', 'old $i')];
      final text = [for (var i = 0; i < 3001; i++) 'new $i'].join('\n');
      final replaced = read(text, known);

      expect(textOf(replaced), text);
      expect(replaced[2999].id, '2999');
      expect(replaced[3000].id, 'n1');
    });
  });

  test('each edit names what changed, deletions first', () {
    expect(editsBetween(abc, lines({'n': 'zero', 'a': 'ONE', 'c': 'three'})), [
      const DeleteLine('b'),
      const InsertLine('n', after: null, text: 'zero'),
      const EditLine('a', 'ONE'),
    ]);
  });

  test('an edit that fits no line is refused', () {
    for (final edit in const [
      EditLine('x', ''),
      DeleteLine('x'),
      InsertLine('a', after: null, text: ''),
      InsertLine('x', after: 'y', text: ''),
    ]) {
      expect(
        () => withEdits(abc, [edit]),
        throwsA(isA<EditDoesNotFit>()),
        reason: '$edit',
      );
    }
  });

  test('an edit reads back from its JSON', () {
    for (final edit in const [
      InsertLine('x', after: null, text: 't'),
      InsertLine('x', after: 'a', text: 't'),
      EditLine('x', 't'),
      DeleteLine('x'),
    ]) {
      expect(ReportEdit.fromJson(edit.toJson()), edit);
    }
  });

  test('the edits between two texts always lead from one to the other', () {
    final random = Random(21);
    String text() => [
      for (var i = random.nextInt(8); i > 0; i--)
        ['', 'a', 'b', 'c', 'd'][random.nextInt(5)],
    ].join('\n');
    for (var round = 0; round < 3000; round++) {
      final from = linesOf(text(), const []);
      final wanted = text();
      final to = linesOf(wanted, from);
      final edits = editsBetween(from, to);

      expect(textOf(to), wanted);
      expect(withEdits(from, edits), to);
      expect({for (final edit in edits) edit.line}, hasLength(edits.length));
    }
  });

  group('carried over to lines changed elsewhere', () {
    String carried(String text, Map<String, String> to) =>
        carriedOver(text, from: abc, to: lines(to)).text;

    test('changes of different lines both count', () {
      expect(
        carried('ONE\ntwo\nthree', {
          'a': 'one',
          'b': 'two',
          'x': 'new',
          'c': 'THREE',
        }),
        'ONE\ntwo\nnew\nTHREE',
      );
    });

    test('a line changed on both sides stays twice, theirs first', () {
      expect(
        carried('one\nmine\nthree', {'a': 'one', 'b': 'theirs', 'c': 'three'}),
        'one\ntheirs\nmine\nthree',
      );
    });

    test('the same change on both sides stays once', () {
      expect(
        carried('one\nsame\nthree', {'a': 'one', 'b': 'same', 'c': 'three'}),
        'one\nsame\nthree',
      );
    });

    test('a line deleted there goes, unless it was changed here', () {
      expect(
        carried('one\ntwo\nthree', {'a': 'one', 'c': 'three'}),
        'one\nthree',
      );
      expect(
        carried('one\nmine\nthree', {'a': 'one', 'c': 'three'}),
        'one\nmine\nthree',
      );
    });

    test('a line deleted here goes, unless it was changed there', () {
      expect(
        carried('one\nthree', {'a': 'one', 'b': 'two', 'c': 'three'}),
        'one\nthree',
      );
      expect(
        carried('one\nthree', {'a': 'one', 'b': 'theirs', 'c': 'three'}),
        'one\ntheirs\nthree',
      );
    });

    test('new lines stay in order below the line they follow', () {
      expect(
        carried('one\nx\ny\ntwo\nthree', {
          'a': 'one',
          'b': 'two',
          'c': 'three',
        }),
        'one\nx\ny\ntwo\nthree',
      );
    });
  });

  group('the cursor', () {
    /// Where `|` in [text] is once [text] is carried over to [to], as `|` in the new text.
    String moved(String text, Map<String, String> to) {
      final at = text.indexOf('|');
      final carried = carriedOver(
        text.replaceFirst('|', ''),
        from: abc,
        to: lines(to),
      );
      final place = carried.placeOf(at);
      return carried.text.replaceRange(place, place, '|');
    }

    test('stays by its letter when lines come and go above it', () {
      expect(
        moved('one\ntw|o\nthree', {
          'x': 'new',
          'a': 'one',
          'b': 'two',
          'c': 'three',
        }),
        'new\none\ntw|o\nthree',
      );
      expect(moved('one\ntwo\nth|ree', {'c': 'three'}), 'th|ree');
    });

    test('moves with its line when the line changes ahead of it', () {
      expect(
        moved('one\ntw|o\nthree', {'a': 'one', 'b': 'my two', 'c': 'three'}),
        'one\nmy tw|o\nthree',
      );
      expect(
        moved('one\nt|wo\nthree', {'a': 'one', 'b': 'twofold', 'c': 'three'}),
        'one\nt|wofold\nthree',
      );
    });

    test('stays in what was typed when the line splits in two', () {
      expect(
        moved('one\nmin|e\nthree', {'a': 'one', 'b': 'theirs', 'c': 'three'}),
        'one\ntheirs\nmin|e\nthree',
      );
    });

    test('goes to the end of the line above when its line is deleted', () {
      expect(
        moved('one\ntw|o\nthree', {'a': 'one', 'c': 'three'}),
        'one|\nthree',
      );
      expect(
        moved('on|e\ntwo\nthree', {'b': 'two', 'c': 'three'}),
        '|two\nthree',
      );
      expect(moved('one\ntw|o\nthree', {}), '|');
    });

    test('stays at the ends of the text', () {
      expect(moved('|one\ntwo\nthree', {'a': 'one'}), '|one');
      expect(
        moved('one\ntwo\nthree|', {'a': 'one', 'c': 'three'}),
        'one\nthree|',
      );
    });

    test('is always inside the text', () {
      final random = Random(7);
      String text() => [
        for (var i = random.nextInt(6); i > 0; i--)
          ['', 'ab', 'abc', 'c'][random.nextInt(4)],
      ].join('\n');
      for (var round = 0; round < 3000; round++) {
        final from = linesOf(text(), const []);
        final mine = text();
        final carried = carriedOver(
          mine,
          from: from,
          to: linesOf(text(), from),
        );
        for (var at = 0; at <= mine.length; at++) {
          expect(carried.placeOf(at), inInclusiveRange(0, carried.text.length));
        }
      }
    });
  });

  test('every kind of line break becomes one', () {
    expect(withPlainBreaks('a\r\nb\rc\nd'), 'a\nb\nc\nd');
  });

  test('new ids are ones the server takes', () {
    expect(newReportId(), matches(RegExp(r'^[0-9a-f]{32}$')));
    expect(newReportId(), isNot(newReportId()));
  });
}
