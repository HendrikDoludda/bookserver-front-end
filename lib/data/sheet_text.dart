import 'package:bookserver/data/workbook.dart';

/// Turns what is typed into a cell into its value and back, in German or in English, the two
/// languages the server shows numbers in.
class SheetText {
  const SheetText({required this.german});

  SheetText.of(String language)
    : german = language.split(RegExp('[-_]')).first == 'de';

  final bool german;

  String get _yes => german ? 'WAHR' : 'TRUE';
  String get _no => german ? 'FALSCH' : 'FALSE';

  /// What [typed] means in a cell of [format]. What isn't clearly something else is text, as is
  /// all that follows a `'`.
  CellValue read(String typed, CellFormat format) {
    final text = typed
        .replaceAll(RegExp(r'\r\n?'), '\n')
        .replaceAll(_control, '');
    if (text.isEmpty) {
      return const EmptyCell();
    }
    if (format == CellFormat.text) {
      return TextCell(text);
    }
    if (text.startsWith("'")) {
      return TextCell(text.substring(1));
    }
    final plain = text.trim();
    if (plain.length > 1 && plain.startsWith('=')) {
      return FormulaCell(plain.substring(1).trim());
    }
    final upper = plain.toUpperCase();
    if (upper == 'TRUE' || upper == _yes) {
      return const BoolCell(true);
    }
    if (upper == 'FALSE' || upper == _no) {
      return const BoolCell(false);
    }
    return _number(plain, format) ?? _date(plain) ?? TextCell(text);
  }

  /// [value] as it is typed into a cell of [format]: [read] makes it of this again.
  String write(CellValue value, CellFormat format) => switch (value) {
    TextCell(:final text) =>
      format == CellFormat.text || read(text, format) == value
          ? text
          : "'$text",
    FormulaCell(:final formula) => '=$formula',
    _ => show(value, format),
  };

  /// [value] as a cell of [format] shows it, roughly: the server knows its exact format.
  String show(CellValue value, CellFormat format) => switch (value) {
    EmptyCell() || FormulaCell() => '',
    TextCell(:final text) => text,
    NumberCell(:final number, :final percent) =>
      percent || format == CellFormat.percent
          // Rounded to the digits a double is exact to: 0.07 * 100 is 7.000000000000001.
          ? '${_digits(double.parse((number * 100).toStringAsPrecision(15)))}${german ? ' %' : '%'}'
          : _digits(number),
    DateCell(:final date) => _written(date),
    BoolCell(:final value) => value ? _yes : _no,
    ErrorCell(:final error) => error,
  };

  /// [value] as the server will show it in [look]; null where only the server can tell: a number
  /// as a date depends on the file.
  String? showIn(CellValue value, NumberLook look) {
    final decimals = look.decimals;
    return switch (value) {
      NumberCell(:final number) => switch (look.kind) {
        NumberKind.date => null,
        NumberKind.standard || NumberKind.text => _digits(number),
        NumberKind.number => _fixed(number, decimals),
        NumberKind.thousands => _fixed(number, decimals, grouped: true),
        NumberKind.percent => switch (_fixed(number * 100, decimals)) {
          final text? => '$text%',
          null => null,
        },
        NumberKind.currency => _money(number, look),
      },
      DateCell(:final date) =>
        look.kind == NumberKind.date && !date.contains(':')
            ? _written(date)
            : null,
      _ => show(value, CellFormat.number),
    };
  }

  String? _money(double number, NumberLook look) {
    final text = _fixed(number.abs(), look.decimals, grouped: true);
    if (text == null) {
      return null;
    }
    final minus = number < 0 ? '-' : '';
    return switch (look.currency) {
      Currency.dollar => '$minus\$$text',
      Currency.pound => '$minus£$text',
      Currency.euro => '$minus$text €',
      null => null,
    };
  }

  /// Null for a number too large to be written out.
  String? _fixed(double number, int decimals, {bool grouped = false}) {
    if (number.abs() >= 1e15) {
      return null;
    }
    var [whole, ...rest] = number.toStringAsFixed(decimals).split('.');
    if (grouped) {
      whole = whole.replaceAllMapped(
        RegExp(r'\B(?=(\d{3})+$)'),
        (_) => german ? '.' : ',',
      );
    }
    return rest.isEmpty ? whole : '$whole${german ? ',' : '.'}${rest.single}';
  }

  static final _control = RegExp(r'[\x00-\x08\x0B-\x1F]');

  String _digits(double number) {
    final whole =
        number == number.roundToDouble() && number.abs() < 1000000000000000;
    final text = whole
        ? number.toInt().toString()
        : (number.abs() < 1000000000000000
                  ? number.toString()
                  : number.toStringAsExponential())
              .toUpperCase();
    return german ? text.replaceFirst('.', ',') : text;
  }

  /// Leading zeros and more than 15 digits, which a number would lose, are a code's, such as a
  /// postcode's: no number.
  NumberCell? _number(String text, CellFormat format) {
    final (group, point) = german ? (r'\.', ',') : (',', r'\.');
    final match = RegExp(
      '^([+-]?)(0|[1-9]\\d{0,14}|[1-9]\\d{0,2}(?:$group\\d{3}){1,4})?'
      '(?:$point(\\d+))?(?:[eE]([+-]\\d{1,3}))?(\\s?%)?\$',
    ).firstMatch(text);
    if (match == null || (match[2] == null && match[3] == null)) {
      return null;
    }
    final typedPercent = match[5] != null;
    final isPercent = typedPercent || format == CellFormat.percent;
    final whole = (match[2] ?? '0').replaceAll(RegExp('[.,]'), '');
    // Moved in the text, the point costs no exactness.
    final exponent = int.parse(match[4] ?? '0') - (isPercent ? 2 : 0);
    final number = double.parse(
      '${match[1]}$whole.${match[3] ?? '0'}e$exponent',
    );
    return number.isFinite
        ? NumberCell(
            number,
            percent: typedPercent && format != CellFormat.percent,
          )
        : null;
  }

  static final _time = RegExp(
    r'^(\d{1,2}):(\d{2})(?::(\d{2}))?(?:\s?([AaPp])[Mm])?$',
  );
  static final _isoDay = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');
  static final _germanDay = RegExp(r'^(\d{1,2})\.(\d{1,2})\.(\d{4}|\d{2})$');
  static final _englishDay = RegExp(r'^(\d{1,2})/(\d{1,2})/(\d{4}|\d{2})$');

  DateCell? _date(String text) {
    final split = text.indexOf(RegExp('[ T]'));
    final first = split < 0 ? text : text.substring(0, split);
    if (_day(first) case final day?) {
      if (split < 0) {
        return DateCell(day);
      }
      final time = _clock(text.substring(split + 1).trim());
      return switch (time) {
        null => null,
        // As the server writes midnight.
        '00:00:00' => DateCell(day),
        _ => DateCell('${day}T$time'),
      };
    }
    return switch (_clock(text)) {
      final time? => DateCell(time),
      null => null,
    };
  }

  String? _day(String text) {
    final int year, month, day;
    if (_isoDay.firstMatch(text) case final match?) {
      (year, month, day) = (
        int.parse(match[1]!),
        int.parse(match[2]!),
        int.parse(match[3]!),
      );
    } else if ((german ? _germanDay : _englishDay).firstMatch(text)
        case final match?) {
      final (one, two) = (int.parse(match[1]!), int.parse(match[2]!));
      final typed = int.parse(match[3]!);
      (month, day) = german ? (two, one) : (one, two);
      // Excel's own rule for two digits.
      year = match[3]!.length == 4 ? typed : typed + (typed < 30 ? 2000 : 1900);
    } else {
      return null;
    }
    // The 31st of a month without one comes out as another day.
    final date = DateTime.utc(year, month, day);
    if (year < 1900 || date.month != month || date.day != day) {
      return null;
    }
    return '${'$year'.padLeft(4, '0')}-${_two(month)}-${_two(day)}';
  }

  String? _clock(String text) {
    final match = _time.firstMatch(text);
    if (match == null || (german && match[4] != null)) {
      return null;
    }
    var hour = int.parse(match[1]!);
    if (match[4]?.toLowerCase() case final half?) {
      if (hour < 1 || hour > 12) {
        return null;
      }
      hour = hour % 12 + (half == 'p' ? 12 : 0);
    }
    final (minute, second) = (int.parse(match[2]!), int.parse(match[3] ?? '0'));
    return hour > 23 || minute > 59 || second > 59
        ? null
        : '${_two(hour)}:${_two(minute)}:${_two(second)}';
  }

  String _written(String date) {
    final parts = date.split('T');
    final hasDay = parts.first.contains('-');
    final time = hasDay ? parts.elementAtOrNull(1) : parts.first;
    return [
      if (hasDay)
        switch (parts.first.split('-')) {
          [final year, final month, final day] =>
            german
                ? '$day.$month.$year'
                : '${int.parse(month)}/${int.parse(day)}/$year',
          _ => parts.first,
        },
      if (time != null)
        time.endsWith(':00') ? time.substring(0, time.length - 3) : time,
    ].join(' ');
  }

  static String _two(int number) => '$number'.padLeft(2, '0');
}

/// What is wrong with a formula at first sight.
enum FormulaProblem {
  /// `;` between its parts, as Excel shows it in German.
  semicolon,

  /// A bracket or a quote stays open, or something is missing at its end.
  open,
}

/// Looks [formula] through for what is quickly mistyped; the server checks the rest.
FormulaProblem? formulaProblem(String formula) {
  final brackets = <String>[];
  String? quote;
  for (final char in formula.split('')) {
    if (quote != null) {
      // A doubled quote inside a text closes it and opens it again: the same in the end.
      quote = char == quote ? null : quote;
      continue;
    }
    // Between square brackets stands the name of a table's column.
    if (brackets.lastOrNull == '[' && char != '[' && char != ']') {
      continue;
    }
    switch (char) {
      case '"' || "'":
        quote = char;
      case '(' || '{' || '[':
        brackets.add(char);
      case ')' || '}' || ']':
        final opened = switch (char) {
          ')' => '(',
          '}' => '{',
          _ => '[',
        };
        if (brackets.lastOrNull != opened) {
          return FormulaProblem.open;
        }
        brackets.removeLast();
      // In a constant such as {1;2} it stands between rows.
      case ';' when brackets.lastOrNull != '{':
        return FormulaProblem.semicolon;
    }
  }
  return quote != null ||
          brackets.isNotEmpty ||
          formula.isEmpty ||
          RegExp(r'[-+*/^&=<>,]\s*$').hasMatch(formula)
      ? FormulaProblem.open
      : null;
}
