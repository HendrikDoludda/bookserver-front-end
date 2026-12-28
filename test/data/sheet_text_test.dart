import 'package:bookserver/data/formula_text.dart';
import 'package:bookserver/data/sheet_text.dart';
import 'package:bookserver/data/workbook.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const german = SheetText(german: true);
  const english = SheetText(german: false);

  /// What [typed] becomes in a cell of [format], in German and in English.
  void means(
    String typed, {
    CellValue? inGerman,
    CellValue? inEnglish,
    CellFormat format = CellFormat.number,
  }) {
    expect(
      german.read(typed, format),
      inGerman ?? TextCell(typed),
      reason: '"$typed" in German',
    );
    expect(
      english.read(typed, format),
      inEnglish ?? TextCell(typed),
      reason: '"$typed" in English',
    );
  }

  void both(String typed, CellValue value) =>
      means(typed, inGerman: value, inEnglish: value);

  test('the language is the app\'s, English for any but German', () {
    expect(SheetText.of('de').german, isTrue);
    expect(SheetText.of('de-AT').german, isTrue);
    expect(SheetText.of('en').german, isFalse);
    expect(SheetText.of('fr').german, isFalse);
  });

  test('numbers follow the language', () {
    both('12', const NumberCell(12));
    both(' -7 ', const NumberCell(-7));
    both('0', const NumberCell(0));
    means('1.234,5', inGerman: const NumberCell(1234.5));
    means('1,234.5', inEnglish: const NumberCell(1234.5));
    means('1.234.567', inGerman: const NumberCell(1234567));
    means('0,5', inGerman: const NumberCell(0.5));
    means(',5', inGerman: const NumberCell(0.5));
    means('1.5', inEnglish: const NumberCell(1.5));
    means(
      '1,234',
      inGerman: const NumberCell(1.234),
      inEnglish: const NumberCell(1234),
    );
    both('2E+3', const NumberCell(2000));
  });

  test('what only looks like a number stays text', () {
    for (final typed in [
      '01067',
      '1234567890123456',
      '12 34',
      '1.2.3',
      '12a',
      '5 €',
      '1E5',
      '+',
      '-',
      ',',
      '%',
      '1.23.456',
    ]) {
      means(typed);
    }
  });

  test('a percentage is a number with its sign', () {
    both('12 %', const NumberCell(0.12, percent: true));
    both('12%', const NumberCell(0.12, percent: true));
    // 1.1 / 100 is 0.011000000000000001.
    means('1,1 %', inGerman: const NumberCell(0.011, percent: true));
    means(
      '12',
      format: CellFormat.percent,
      inGerman: const NumberCell(0.12),
      inEnglish: const NumberCell(0.12),
    );
    means(
      '7%',
      format: CellFormat.percent,
      inGerman: const NumberCell(0.07),
      inEnglish: const NumberCell(0.07),
    );
  });

  test('dates follow the language', () {
    means('24.12.2026', inGerman: const DateCell('2026-12-24'));
    means('1.2.26', inGerman: const DateCell('2026-02-01'));
    means('1.2.95', inGerman: const DateCell('1995-02-01'));
    means('12/24/2026', inEnglish: const DateCell('2026-12-24'));
    both('2026-12-24', const DateCell('2026-12-24'));
    means('24.12.2026 9:05', inGerman: const DateCell('2026-12-24T09:05:00'));
    means('24.12.2026 00:00', inGerman: const DateCell('2026-12-24'));
    both('10:30', const DateCell('10:30:00'));
    both('23:59:58', const DateCell('23:59:58'));
    means('12:15 am', inEnglish: const DateCell('00:15:00'));
    means('1:15 PM', inEnglish: const DateCell('13:15:00'));
  });

  test('a day or a time that does not exist stays text', () {
    for (final typed in [
      '31.2.2026',
      '2/31/2026',
      '1.1.1899',
      '1.13.2026',
      '24:00',
      '10:60',
      '13:00 pm',
      '24.12.2026 later',
      '24.12.',
    ]) {
      means(typed);
    }
  });

  test('yes and no, in English anywhere', () {
    both('true', const BoolCell(true));
    both('FALSE', const BoolCell(false));
    means('Wahr', inGerman: const BoolCell(true));
    means('FALSCH', inGerman: const BoolCell(false));
  });

  test('a formula starts with =, a text with a quote', () {
    both('=SUM(A1,B1)', const FormulaCell('SUM(A1,B1)'));
    both(' = A1', const FormulaCell('A1'));
    both('=', const TextCell('='));
    both("'12", const TextCell('12'));
    both("'=A1", const TextCell('=A1'));
    both('', const EmptyCell());
  });

  test('a cell for text takes everything as text', () {
    for (final typed in ['12', '=A1', '24.12.2026', "'a", 'WAHR']) {
      means(typed, format: CellFormat.text);
    }
  });

  test('characters the file cannot hold are left out', () {
    both('a\r\nb\rc\u0007', const TextCell('a\nb\nc'));
  });

  test('what a cell holds is written so that it is read as the same', () {
    for (final text in [german, english]) {
      for (final format in CellFormat.values) {
        for (final value in const [
          EmptyCell(),
          TextCell('plain'),
          TextCell('12'),
          TextCell('=A1'),
          TextCell("'quoted"),
          TextCell('24.12.2026'),
          TextCell('TRUE'),
        ]) {
          expect(text.read(text.write(value, format), format), value);
        }
        if (format == CellFormat.text) {
          continue;
        }
        for (final value in const [
          NumberCell(1234.5),
          NumberCell(-0.07),
          NumberCell(0.1),
          NumberCell(123456789012345),
          NumberCell(1.5e300),
          NumberCell(1e-7),
          DateCell('2026-12-24'),
          DateCell('2026-12-24T10:30:15'),
          DateCell('10:30:00'),
          BoolCell(true),
          BoolCell(false),
          FormulaCell('SUM(A1,B1)'),
        ]) {
          expect(
            text.read(text.write(value, format), format),
            value,
            reason: '$value in a cell for ${format.name}',
          );
        }
      }
    }
    expect(german.write(const NumberCell(0.07), CellFormat.percent), '7 %');
    expect(german.write(const NumberCell(1234.5), CellFormat.number), '1234,5');
    expect(
      english.write(const DateCell('2026-02-01T10:30:00'), CellFormat.date),
      '2/1/2026 10:30',
    );
  });

  test('a formula is looked through for what is quickly mistyped', () {
    for (final formula in [
      'SUM(A1:B2)',
      'IF(A1=";","(",\'My; (sheet\'!A1)',
      'SUM({1;2})',
      'Table1[[#Totals],[A;(b]]',
      '"say ""hi"""',
      '1%',
    ]) {
      expect(
        english.problemOf('=$formula', CellFormat.number),
        isNull,
        reason: formula,
      );
    }
    expect(
      english.problemOf('=SUM(A1;B1)', CellFormat.number),
      FormulaProblem.separator,
    );
    for (final formula in [
      'SUM(A1',
      'A1)',
      '"open',
      'A1+',
      'A1 * ',
      'SUM(A1}',
    ]) {
      expect(
        english.problemOf('=$formula', CellFormat.number),
        FormulaProblem.open,
        reason: formula,
      );
    }
  });

  test('a formula is typed and shown in German, and English in the file', () {
    const typed = '=WENN(A1>0,5;SUMME(A1;B1);WAHR)';
    const held = FormulaCell('IF(A1>0.5,SUM(A1,B1),TRUE)');
    expect(german.read(typed, CellFormat.number), held);
    expect(german.write(held, CellFormat.number), typed);
    expect(english.write(held, CellFormat.number), '=${held.formula}');
    expect(german.problemOf(typed, CellFormat.number), isNull);
    expect(german.problemOf('1,5;2', CellFormat.number), isNull);
    expect(german.problemOf('=1+', CellFormat.text), isNull);
  });

  test('an error shows as Excel has it in the language', () {
    const missing = ErrorCell('#N/A');
    expect(german.write(missing, CellFormat.number), '#NV');
    expect(english.write(missing, CellFormat.number), '#N/A');
    expect(
      german.show(const ErrorCell('#DIV/0!'), CellFormat.number),
      '#DIV/0!',
    );
  });

  test('a number shows in the format chosen before the server has it', () {
    String? shown(
      double number,
      NumberKind kind, [
      int decimals = 0,
      Currency? currency,
    ]) => german.showIn(NumberCell(number), (
      kind: kind,
      decimals: decimals,
      currency: currency,
    ));
    expect(shown(1234.5, NumberKind.standard), '1234,5');
    expect(shown(1234.5, NumberKind.number, 2), '1234,50');
    expect(shown(-1234567.891, NumberKind.thousands, 2), '-1.234.567,89');
    expect(shown(999, NumberKind.thousands), '999');
    expect(shown(0.125, NumberKind.percent, 1), '12,5%');
    expect(shown(-5, NumberKind.currency, 2, Currency.euro), '-5,00 €');
    expect(shown(-5, NumberKind.currency, 2, Currency.dollar), r'-$5,00');
    expect(
      english.showIn(const NumberCell(1234), (
        kind: NumberKind.currency,
        decimals: 1,
        currency: Currency.pound,
      )),
      '£1,234.0',
    );
    expect(shown(1e18, NumberKind.number), isNull);
    expect(shown(46380, NumberKind.date), isNull);
    const date = (kind: NumberKind.date, decimals: 0, currency: null);
    expect(german.showIn(const DateCell('2026-12-24'), date), '24.12.2026');
    expect(german.showIn(const DateCell('10:30:00'), date), isNull);
    expect(german.showIn(const TextCell('x'), date), 'x');
  });
}
