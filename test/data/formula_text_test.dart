import 'dart:convert';
import 'dart:io';

import 'package:bookserver/data/formula_text.dart';
import 'package:bookserver/data/sheet_functions.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const german = FormulaText(german: true);
  const english = FormulaText(german: false);

  test('a German formula and the one in the file become each other', () {
    for (final (typed, file) in [
      ('SUMME(A1;B1)', 'SUM(A1,B1)'),
      ('A1*0,5+1,5E-3', 'A1*0.5+1.5E-3'),
      ('WENN(A1="a;b,c";WAHR;FALSCH)', 'IF(A1="a;b,c",TRUE,FALSE)'),
      ('WAHR()', 'TRUE()'),
      ("'WAHR; 1,5'!A1+WAHR!B2", "'WAHR; 1,5'!A1+WAHR!B2"),
      ('VERGLEICH(4;{1,5.2;3.WAHR};0)', 'MATCH(4,{1.5,2;3,TRUE},0)'),
      ('WENNFEHLER(A1;#NV)', 'IFERROR(A1,#N/A)'),
      ('#BEZUG!+#DIV/0!', '#REF!+#DIV/0!'),
      ('WENNNV(A1; "")', '_xlfn.IFNA(A1, "")'),
      ('STABW.S(A1:A9)', '_xlfn.STDEV.S(A1:A9)'),
      (
        'SUMME(Obst[[#Diese Zeile];[Preis, netto]])',
        'SUM(Obst[[#This Row],[Preis, netto]])',
      ),
      ('ZEILEN(Obst[#Alle])', 'ROWS(Obst[#All])'),
      ("Obst[a'[b;c]", "Obst[a'[b;c]"),
      ('LOG10(A1)%', 'LOG10(A1)%'),
      (r'$A$1:B$2', r'$A$1:B$2'),
      // Unknown here, so nothing of it is hidden.
      ('_xlfn.WHATEVER(1;2)', '_xlfn.WHATEVER(1,2)'),
      ('_xlfn.SUM(1)', '_xlfn.SUM(1)'),
      ('SUMME((A1;B1))', 'SUM((A1,B1))'),
    ]) {
      expect(german.toFile(typed), file);
      expect(german.fromFile(file), typed);
    }
  });

  test('every function comes back as it was, in both languages', () {
    expect({
      for (final it in sheetFunctions) it.german,
    }, hasLength(sheetFunctions.length));
    for (final function in sheetFunctions) {
      final file =
          '${function.isNewer ? '_xlfn.' : ''}${function.name}(A1,1.5)';
      expect(german.fromFile(file), '${function.german}(A1;1,5)');
      expect(english.fromFile(file), '${function.name}(A1,1.5)');
      expect(german.toFile(german.fromFile(file)), file);
      expect(english.toFile(english.fromFile(file)), file);
      expect(
        german.toFile('${function.name.toLowerCase()}(A1;1,5)'),
        file,
        reason: 'an English name works in German too',
      );
    }
  });

  test('a formula that cannot be read stays as the file has it', () {
    for (final broken in ['SUM("a,1.5', 'SUM(A1;B1)', 'Fruit[a,1.5']) {
      expect(german.fromFile(broken), broken);
    }
  });

  test('another language\'s signs are noticed', () {
    for (final typed in ['SUMME(A1,B1)', '1.5', 'A1+24.12.2026', '{1,A1}']) {
      expect(german.problem(typed), FormulaProblem.separator, reason: typed);
    }
    for (final typed in ['SUMME(1,5;,5)', '{1.2;3,5.4}', '"1.5"&\'a.b\'!A1']) {
      expect(german.problem(typed), isNull, reason: typed);
    }
    expect(english.problem('SUM(A1;B1)'), FormulaProblem.separator);
    expect(english.problem('{1;2}'), isNull);
  });

  group('help', () {
    /// At the `|` in [line].
    FormulaHelp? at(FormulaText text, String line) =>
        text.helpAt(line.replaceFirst('|', ''), line.indexOf('|'));
    List<String> names(FormulaText text, String line) => [
      for (final it in at(text, line)?.suggestions ?? const <SheetFunction>[])
        it.nameIn(german: text.german),
    ];
    (String, int)? call(FormulaText text, String line) =>
        switch (at(text, line)?.call) {
          final call? => (call.function.name, call.argument),
          null => null,
        };

    test('suggests functions by the start of their name', () {
      expect(names(english, '=sumi|'), ['SUMIF', 'SUMIFS']);
      expect(names(german, '=1+summew|'), ['SUMMEWENN', 'SUMMEWENNS']);
      expect(names(german, '=VLOOK|'), [
        'SVERWEIS',
      ], reason: 'by its English name');
      expect(at(german, ' =1+zäh|')!.start, 4);
      final all = names(english, '=S|');
      expect(all, hasLength(8));
      expect(all, containsAll(['SUM', 'SUMIF', 'SQRT']));
      expect(all, isNot(contains('SIN')), reason: 'common ones first');
    });

    test('suggests nothing where no function begins', () {
      for (final line in [
        'SU|',
        '=',
        '=|',
        '="SU|',
        "='SU|",
        '=S|UM(A1)',
        '=SUM|(A1)',
        '=Trips!S|',
        '=A1:S|',
        '=Fruit[S|',
        '=XYZ|',
        '=OFFS|',
        '=FALS|',
      ]) {
        expect(names(english, line), isEmpty, reason: line);
      }
    });

    test('knows the argument at the cursor', () {
      expect(call(english, '=IF(A1>1,|'), ('IF', 1));
      expect(call(english, '=IF(SUM(A1,B1),|'), ('IF', 1));
      expect(call(english, '=IF(SUM(A1,|B1),2)'), ('SUM', 1));
      expect(call(english, '=IF(A1=",(",{1,2;3,4},|'), ('IF', 2));
      expect(call(german, '=SVERWEIS(0,5;A1:B2;|'), ('VLOOKUP', 2));
      expect(call(english, '=SUM(A1)|'), isNull);
      expect(call(english, '=SUM((A1,|'), isNull, reason: 'a plain bracket');
      expect(call(english, '=NOBODY(|'), isNull);
    });

    test('knows where a cell can stand', () {
      bool takes(FormulaText text, String line) {
        final (from, to) = (line.indexOf('|'), line.lastIndexOf('|'));
        final typed = line.replaceAll('|', '');
        return text.takesReference(typed, from, from == to ? to : to - 1);
      }

      for (final line in [
        '=|',
        '=1+|',
        '=SUM(|',
        '=SUM(A1,|)',
        '=SUM( | )',
        '=A1:|',
        '=|A1|*2',
        '={1,2}+|',
      ]) {
        expect(takes(english, line), isTrue, reason: line);
      }
      for (final line in [
        '|=1',
        'a|',
        '=A1|',
        '=SUM(A1)|',
        '=|A1',
        '="a,|',
        '=1+|SUM(A1)',
        '=SUM(A1;|',
      ]) {
        expect(takes(english, line), isFalse, reason: line);
      }
      expect(takes(german, '=SUMME(A1;|'), isTrue);
    });
  });

  test('exactly the functions the server works out are offered', () {
    final server = File('test/fixtures/reports/functions.txt')
        .readAsLinesSync();
    final offered = {
      for (final it in sheetFunctions)
        if (it.isOffered) it.name,
    };
    expect(offered, {...server, 'TODAY', 'NOW'});
  });

  test('the texts of every common function are there, and fit it', () {
    final catalog = jsonDecode(
      File(Catalog.builtInEnglishAsset).readAsStringSync(),
    ) as Map<String, Object?>;
    final texts = catalog['sheet_functions']! as Map<String, Object?>;
    final wanted = <String>{};
    for (final it in sheetFunctions.where((it) => it.isCommon)) {
      expect(it.isOffered, isTrue, reason: it.name);
      wanted.add(it.description.split('.').last);
      if (it.hasArguments) {
        final key = it.arguments.split('.').last;
        wanted.add(key);
        final arguments = (texts[key]! as String).split('; ');
        expect(arguments.last == '…', it.repeats > 0, reason: it.name);
        expect(arguments.length, greaterThan(it.repeats), reason: it.name);
      }
    }
    expect(texts.keys.toSet(), wanted);
  });
}
