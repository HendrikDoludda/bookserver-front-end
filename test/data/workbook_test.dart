import 'package:bookserver/data/workbook.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test("a sheet's name is checked by Excel's rules", () {
    const others = ['Costs', 'Übersicht'];
    for (final name in [
      'Trips',
      "It's 5 & more",
      'Cost',
      'a' * 31,
      '😀' * 15,
    ]) {
      expect(sheetNameProblem(name, others), isNull, reason: name);
    }
    for (final name in [
      '',
      ' ',
      'a' * 32,
      // Excel counts an emoji as two.
      '😀' * 16,
      for (final sign in r'[]:*?/\'.split('')) 'a${sign}b',
      'a\nb',
      "'a",
      "a'",
      'history',
    ]) {
      expect(
        sheetNameProblem(name, others),
        'errors.sheet_name_invalid',
        reason: name,
      );
    }
    for (final name in ['Costs', 'COSTS', 'übersicht']) {
      expect(
        sheetNameProblem(name, others),
        'errors.sheet_name_taken',
        reason: name,
      );
    }
  });
}
