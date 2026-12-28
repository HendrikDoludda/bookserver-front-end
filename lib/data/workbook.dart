import 'dart:math';

import 'package:bookserver/data/reports_api.dart';
import 'package:bookserver/data/sheet_rules.dart';
import 'package:flutter/foundation.dart';

/// A cell's place in its sheet, both counted from 1.
typedef Place = ({int row, int column});

/// The size of Excel's sheets.
const lastPlace = (row: 1048576, column: 16384);

/// A column's letters: `A` for 1, `AA` for 27.
String columnName(int column) {
  var (name, left) = ('', column);
  while (left > 0) {
    left--;
    name = String.fromCharCode(0x41 + left % 26) + name;
    left ~/= 26;
  }
  return name;
}

/// Such as `B7`.
String placeName(Place place) => '${columnName(place.column)}${place.row}';

Place _placeOf(String name) {
  final match = RegExp(r'^([A-Z]{1,3})(\d{1,7})$').firstMatch(name);
  if (match == null) {
    throw const FormatException("Not a cell's address.");
  }
  final column = match[1]!.codeUnits.fold(
    0,
    (sum, letter) => sum * 26 + letter - 0x40,
  );
  return (row: int.parse(match[2]!), column: column);
}

/// The cells from [first], at the top left, to [last].
@immutable
class Area {
  const Area(this.first, this.last);

  /// Such as `A1:C1`, or `A1` for one cell.
  factory Area.parse(String name) {
    final [first, ...rest] = name.split(':');
    return Area(
      _placeOf(first),
      rest.isEmpty ? _placeOf(first) : _placeOf(rest.single),
    );
  }

  final Place first;
  final Place last;

  bool contains(Place place) =>
      place.row >= first.row &&
      place.row <= last.row &&
      place.column >= first.column &&
      place.column <= last.column;

  bool get isOneCell => first == last;
  int get rowCount => last.row - first.row + 1;
  int get columnCount => last.column - first.column + 1;

  bool holds(Area other) => contains(other.first) && contains(other.last);

  bool meets(Area other) =>
      first.row <= other.last.row &&
      other.first.row <= last.row &&
      first.column <= other.last.column &&
      other.first.column <= last.column;

  /// The smallest area that holds both.
  Area around(Area other) => Area(
    (
      row: min(first.row, other.first.row),
      column: min(first.column, other.first.column),
    ),
    (
      row: max(last.row, other.last.row),
      column: max(last.column, other.last.column),
    ),
  );

  /// Its cells, row by row.
  Iterable<Place> get places sync* {
    for (var row = first.row; row <= last.row; row++) {
      for (var column = first.column; column <= last.column; column++) {
        yield (row: row, column: column);
      }
    }
  }

  @override
  bool operator ==(Object other) =>
      other is Area && other.first == first && other.last == last;

  @override
  int get hashCode => Object.hash(first, last);

  @override
  String toString() =>
      isOneCell ? placeName(first) : '${placeName(first)}:${placeName(last)}';
}

/// What a cell holds, apart from how it shows.
@immutable
sealed class CellValue {
  const CellValue();

  Map<String, Object?> toJson();

  static CellValue fromJson(Object? json) => switch (json) {
    {'type': 'empty'} => const EmptyCell(),
    {'type': 'text', 'text': final String text} => TextCell(text),
    {'type': 'number', 'number': final num number} => NumberCell(
      number.toDouble(),
    ),
    {'type': 'date', 'date': final String date} => DateCell(date),
    {'type': 'bool', 'bool': final bool value} => BoolCell(value),
    {'type': 'formula', 'formula': final String formula} => FormulaCell(
      formula,
    ),
    {'type': 'error', 'error': final String error} => ErrorCell(error),
    _ => throw const FormatException("Not a cell's value."),
  };

  @override
  bool operator ==(Object other) =>
      other is CellValue && mapEquals(toJson(), other.toJson());

  @override
  int get hashCode => Object.hashAll(toJson().values);

  @override
  String toString() => '${toJson()}';
}

final class EmptyCell extends CellValue {
  const EmptyCell();

  @override
  Map<String, Object?> toJson() => const {'type': 'empty'};
}

final class TextCell extends CellValue {
  const TextCell(this.text);

  final String text;

  @override
  Map<String, Object?> toJson() => {'type': 'text', 'text': text};
}

final class NumberCell extends CellValue {
  const NumberCell(this.number, {this.percent = false});

  final double number;

  /// Typed with a `%` into a cell whose format shows none: its format changes with it.
  final bool percent;

  @override
  Map<String, Object?> toJson() => {
    'type': 'number',
    'number': number,
    if (percent) 'percent': true,
  };
}

/// A date (`2026-12-24`), a time of day (`10:30:00`) or both with a `T` between them.
final class DateCell extends CellValue {
  const DateCell(this.date);

  final String date;

  @override
  Map<String, Object?> toJson() => {'type': 'date', 'date': date};
}

final class BoolCell extends CellValue {
  const BoolCell(this.value);

  final bool value;

  @override
  Map<String, Object?> toJson() => {'type': 'bool', 'bool': value};
}

/// A formula as the file has it, in English and without its `=`.
final class FormulaCell extends CellValue {
  const FormulaCell(this.formula);

  final String formula;

  @override
  Map<String, Object?> toJson() => {'type': 'formula', 'formula': formula};
}

/// An error such as `#N/A`; the server never takes one.
final class ErrorCell extends CellValue {
  const ErrorCell(this.error);

  final String error;

  @override
  Map<String, Object?> toJson() => {'type': 'error', 'error': error};
}

/// What a typed number becomes in a cell.
enum CellFormat {
  number,
  date,
  percent,
  text;

  static CellFormat fromJson(Object? json) =>
      values.asNameMap()[json] ?? number;
}

enum CellAlign { left, center, right }

enum CellVertical { top, center, bottom }

/// From the thinnest to the thickest.
enum LineWidth { thin, medium, thick }

/// A line at a cell's side, in an opaque ARGB colour; null is the default.
typedef CellLine = ({LineWidth width, int? color});

/// The lines at a cell's own sides; the cell beside it may have one at the same place.
typedef CellBorders = ({
  CellLine? left,
  CellLine? right,
  CellLine? top,
  CellLine? bottom,
});

const noBorders = (left: null, right: null, top: null, bottom: null);

CellBorders bordersFromJson(Object? json) => switch (json) {
  final Map<String, Object?> sides => (
    left: _line(sides['left']),
    right: _line(sides['right']),
    top: _line(sides['top']),
    bottom: _line(sides['bottom']),
  ),
  _ => noBorders,
};

CellLine? _line(Object? json) => switch (json) {
  {'width': final String width} => (
    width: LineWidth.values.asNameMap()[width] ?? LineWidth.thin,
    color: colorFromJson(json['color']),
  ),
  _ => null,
};

/// The opaque ARGB value of a `#rrggbb`.
int? colorFromJson(Object? json) => json is String && json.length == 7
    ? switch (int.tryParse(json.substring(1), radix: 16)) {
        final rgb? => 0xFF000000 | rgb,
        null => null,
      }
    : null;

String colorToJson(int color) =>
    '#${(color & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

enum NumberKind { standard, number, thousands, currency, percent, date, text }

enum Currency { euro, dollar, pound }

/// How numbers show, of the ways offered; [currency] belongs to [NumberKind.currency] alone.
typedef NumberLook = ({NumberKind kind, int decimals, Currency? currency});

const mostDecimals = 10;

/// Whether numbers in [look] have decimals to choose.
bool hasDecimals(NumberLook look) => switch (look.kind) {
  NumberKind.number ||
  NumberKind.thousands ||
  NumberKind.currency ||
  NumberKind.percent => true,
  NumberKind.standard || NumberKind.date || NumberKind.text => false,
};

/// How cells look. The colours are opaque ARGB values; null is the default.
@immutable
class CellLook {
  const CellLook({
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strikethrough = false,
    this.size,
    this.color,
    this.fill,
    this.align,
    this.vertical = CellVertical.bottom,
    this.wrap = false,
    this.borders = noBorders,
    this.format = CellFormat.number,
    this.numberLook,
  });

  final bool bold;
  final bool italic;
  final bool underline;
  final bool strikethrough;

  /// In points; null for the sheet's default.
  final double? size;
  final int? color;
  final int? fill;

  /// Null when it follows from the value.
  final CellAlign? align;
  final CellVertical vertical;

  /// Whether a long text goes on in a new line.
  final bool wrap;
  final CellBorders borders;
  final CellFormat format;

  /// Null for a format that isn't offered here.
  final NumberLook? numberLook;

  /// What isn't given stays; [size], [color], [fill] and [align] are given as functions, as null
  /// is a value of theirs.
  CellLook copyWith({
    bool? bold,
    bool? italic,
    bool? underline,
    bool? strikethrough,
    double? Function()? size,
    int? Function()? color,
    int? Function()? fill,
    CellAlign? Function()? align,
    CellVertical? vertical,
    bool? wrap,
    CellBorders? borders,
  }) => CellLook(
    bold: bold ?? this.bold,
    italic: italic ?? this.italic,
    underline: underline ?? this.underline,
    strikethrough: strikethrough ?? this.strikethrough,
    size: size == null ? this.size : size(),
    color: color == null ? this.color : color(),
    fill: fill == null ? this.fill : fill(),
    align: align == null ? this.align : align(),
    vertical: vertical ?? this.vertical,
    wrap: wrap ?? this.wrap,
    borders: borders ?? this.borders,
    format: format,
    numberLook: numberLook,
  );

  /// This look with numbers shown as [look].
  CellLook withNumbers(NumberLook look) => _formatted(look, switch (look.kind) {
    NumberKind.date => CellFormat.date,
    NumberKind.percent => CellFormat.percent,
    NumberKind.text => CellFormat.text,
    _ => CellFormat.number,
  });

  /// This look with numbers shown as in [other].
  CellLook withNumbersOf(CellLook other) =>
      _formatted(other.numberLook, other.format);

  CellLook _formatted(NumberLook? numberLook, CellFormat format) => CellLook(
    bold: bold,
    italic: italic,
    underline: underline,
    strikethrough: strikethrough,
    size: size,
    color: color,
    fill: fill,
    align: align,
    vertical: vertical,
    wrap: wrap,
    borders: borders,
    format: format,
    numberLook: numberLook,
  );

  /// What to send for a cell that has this look instead of [old], in a sheet whose text is
  /// [defaultSize] points large.
  Map<String, Object?> changesFrom(CellLook old, double defaultSize) {
    String side(CellLine? line) => switch (line?.width) {
      null => 'none',
      LineWidth.thin => 'thin',
      _ => 'thick',
    };
    final (mine, theirs) = (borders, old.borders);
    final sides = {
      if (mine.left?.width != theirs.left?.width) 'left': side(mine.left),
      if (mine.right?.width != theirs.right?.width) 'right': side(mine.right),
      if (mine.top?.width != theirs.top?.width) 'top': side(mine.top),
      if (mine.bottom?.width != theirs.bottom?.width)
        'bottom': side(mine.bottom),
    };
    return {
      if (bold != old.bold) 'bold': bold,
      if (italic != old.italic) 'italic': italic,
      if (underline != old.underline) 'underline': underline,
      if (strikethrough != old.strikethrough) 'strikethrough': strikethrough,
      if (size != old.size) 'size': size ?? defaultSize,
      if (color != old.color) 'color': _written(color),
      if (fill != old.fill) 'fill': _written(fill),
      if (align != old.align) 'align': align?.name ?? 'auto',
      if (vertical != old.vertical) 'vertical': vertical.name,
      if (wrap != old.wrap) 'wrap': wrap,
      if (sides.isNotEmpty) 'borders': sides,
      if (numberLook case final look? when look != old.numberLook)
        'number_format': {
          'kind': look.kind.name,
          'decimals': look.decimals,
          'currency': ?look.currency?.name,
        },
    };
  }

  static String _written(int? color) =>
      color == null ? 'none' : colorToJson(color);

  static CellLook fromJson(Object? json) => switch (json) {
    final Map<String, Object?> look => CellLook(
      bold: look['bold'] == true,
      italic: look['italic'] == true,
      underline: look['underline'] == true,
      strikethrough: look['strikethrough'] == true,
      size: (look['size'] as num?)?.toDouble(),
      color: colorFromJson(look['color']),
      fill: colorFromJson(look['fill']),
      align: CellAlign.values.asNameMap()[look['align']],
      vertical:
          CellVertical.values.asNameMap()[look['vertical']] ??
          CellVertical.bottom,
      wrap: look['wrap'] == true,
      borders: bordersFromJson(look['borders']),
      format: CellFormat.fromJson(look['format']),
      numberLook: _numberLook(look['number_format']),
    ),
    _ => throw const FormatException("Not a cell's look."),
  };

  static NumberLook? _numberLook(Object? json) => switch (json) {
    {'kind': final String kind, 'decimals': final int decimals} =>
      switch (NumberKind.values.asNameMap()[kind]) {
        final kind? => (
          kind: kind,
          decimals: decimals,
          currency: Currency.values.asNameMap()[json['currency']],
        ),
        null => null,
      },
    _ => null,
  };

  Object get _parts => (
    (bold, italic, underline, strikethrough),
    (size, color, fill),
    (align, vertical, wrap),
    borders,
    (format, numberLook),
  );

  @override
  bool operator ==(Object other) => other is CellLook && other._parts == _parts;

  @override
  int get hashCode => _parts.hashCode;
}

/// A cell as the file has it.
class SheetCell {
  const SheetCell({
    this.value = const EmptyCell(),
    this.shown = '',
    this.look = const CellLook(),
    this.numeric = false,
    this.outdated = false,
    this.rules = const [],
    this.scales = const {},
  });

  final CellValue value;

  /// Its text in the sheet, in the format it has.
  final String shown;
  final CellLook look;

  /// Whether [shown] is a number, which stands at the right.
  final bool numeric;

  /// Whether its result has yet to be worked out by a program that calculates.
  final bool outdated;

  /// The [SheetRule.id] of each rule that was true of it in the file; an empty one lacks them.
  final List<int> rules;

  /// The fill each rule with a [ScaleTest] gave it, by the rule's id.
  final Map<int, int> scales;
}

/// What a formula comes to: its text in the sheet, whether that is a number, and whether only
/// Excel can work it out.
typedef CellResult = ({String shown, bool numeric, bool outdated});

/// The formulas of one sheet with their results, as the server answers them.
Map<Place, CellResult> resultsFromJson(Object? json) => switch (json) {
  {'results': final List<Object?> results} => {
    for (final result in results)
      ...switch (result) {
        {'cell': final String name, 'shown': final String shown} => {
          _placeOf(name): (
            shown: shown,
            numeric: result['numeric'] == true,
            outdated: result['outdated'] == true,
          ),
        },
        _ => throw const FormatException("Not a cell's result."),
      },
  },
  _ => throw const FormatException("Not a sheet's results."),
};

/// Why a cell is shown but not edited.
enum CellLock {
  array,
  table,
  pivot;

  /// A reason this app doesn't know counts as [array].
  static CellLock fromJson(Object? json) => values.asNameMap()[json] ?? array;
}

/// Columns of one [width], in characters; null for the sheet's default.
typedef SheetColumns = ({int first, int last, double? width, bool hidden});

/// A row that isn't like the others, its [height] in points; null for the default.
typedef SheetRow = ({int row, double? height, bool hidden});

/// One sheet of a workbook.
class Sheet {
  const Sheet({
    required this.number,
    this.protected = false,
    this.frozenRows = 0,
    this.frozenColumns = 0,
    this.defaultWidth,
    this.defaultSize = 11,
    this.columns = const [],
    this.rows = const [],
    this.merged = const [],
    this.locked = const [],
    this.tables = const [],
    this.rules = const [],
    this.rulesLocked = false,
    this.cells = const {},
  });

  final int number;

  /// Its author locked it: it can only be read.
  final bool protected;

  /// How many rows and columns stay in place as it scrolls.
  final int frozenRows;
  final int frozenColumns;
  final double? defaultWidth;

  /// Of a text nobody gave another size, in points.
  final double defaultSize;
  final List<SheetColumns> columns;
  final List<SheetRow> rows;

  /// Areas shown as the one cell at their top left.
  final List<Area> merged;
  final List<(Area, CellLock)> locked;

  /// Tables, whose cells can't be merged.
  final List<Area> tables;

  /// Its conditional formatting, the rule that counts most first.
  final List<SheetRule> rules;

  /// Whether [rules] can only be read.
  final bool rulesLocked;
  final Map<Place, SheetCell> cells;

  SheetCell cellAt(Place place) => cells[place] ?? const SheetCell();

  CellLock? lockAt(Place place) {
    for (final (area, why) in locked) {
      if (area.contains(place)) {
        return why;
      }
    }
    return null;
  }

  static Sheet fromJson(Object? json) {
    if (json case {
      'sheet': final int number,
      'columns': final List<Object?> columns,
      'rows': final List<Object?> rows,
      'merged': final List<Object?> merged,
      'locked': final List<Object?> locked,
      'looks': final List<Object?> looks,
      'cells': final List<Object?> cells,
    }) {
      final known = [for (final look in looks) CellLook.fromJson(look)];
      return Sheet(
        number: number,
        protected: json['protected'] == true,
        frozenRows: json['frozen_rows'] as int? ?? 0,
        frozenColumns: json['frozen_columns'] as int? ?? 0,
        defaultWidth: (json['default_width'] as num?)?.toDouble(),
        defaultSize: (json['default_size'] as num?)?.toDouble() ?? 11,
        columns: [
          for (final entry in columns)
            switch (entry) {
              {'first': final int first, 'last': final int last} => (
                first: first,
                last: last,
                width: (entry['width'] as num?)?.toDouble(),
                hidden: entry['hidden'] == true,
              ),
              _ => throw const FormatException("Not a sheet's columns."),
            },
        ],
        rows: [
          for (final entry in rows)
            switch (entry) {
              {'row': final int row} => (
                row: row,
                height: (entry['height'] as num?)?.toDouble(),
                hidden: entry['hidden'] == true,
              ),
              _ => throw const FormatException("Not a sheet's row."),
            },
        ],
        merged: [for (final area in merged) Area.parse(area! as String)],
        locked: [
          for (final entry in locked)
            switch (entry) {
              {'area': final String area} => (
                Area.parse(area),
                CellLock.fromJson(entry['why']),
              ),
              _ => throw const FormatException("Not a sheet's locked cells."),
            },
        ],
        tables: [
          for (final area in json['tables'] as List<Object?>? ?? const [])
            Area.parse(area! as String),
        ],
        rules: [
          for (final rule in json['rules'] as List<Object?>? ?? const [])
            SheetRule.fromJson(rule),
        ],
        rulesLocked: json['rules_locked'] == true,
        cells: Map.fromEntries([for (final cell in cells) _cell(cell, known)]),
      );
    }
    throw const FormatException('Not a sheet.');
  }

  static MapEntry<Place, SheetCell> _cell(
    Object? json,
    List<CellLook> looks,
  ) => switch (json) {
    {
      'cell': final String name,
      'value': final Object value,
      'look': final int look,
    }
        when look >= 0 && look < looks.length =>
      MapEntry(_placeOf(name), () {
        final held = CellValue.fromJson(value);
        return SheetCell(
          value: held,
          shown:
              json['shown'] as String? ?? (held is TextCell ? held.text : ''),
          look: looks[look],
          numeric: json['numeric'] == true,
          outdated: json['outdated'] == true,
          rules: (json['rules'] as List<Object?>? ?? const []).cast(),
          scales: {
            for (final scale in json['scales'] as List<Object?>? ?? const [])
              if (scale case [final int rule, final Object color])
                rule: ?colorFromJson(color),
          },
        );
      }()),
    _ => throw const FormatException("Not a sheet's cell."),
  };
}

/// An Excel file as it was at [revision], with one [sheet] of it.
class Workbook implements OfficeDocument {
  const Workbook({
    required this.summary,
    required this.revision,
    required this.readOnly,
    required this.sheets,
    this.sheetsLocked = false,
    required this.sheet,
  });

  @override
  final ReportSummary summary;
  final int revision;
  @override
  final DocumentReadOnly? readOnly;

  /// The sheets to be seen, by their numbers; a hidden one's number is missing.
  final List<({int number, String name})> sheets;

  /// Its author locked which sheets it has, and their names.
  final bool sheetsLocked;
  final Sheet sheet;

  static Workbook fromJson(Object? json) => switch (json) {
    {
      'revision': final int revision,
      'sheets': final List<Object?> sheets,
      'sheet': final Object sheet,
    } =>
      Workbook(
        summary: ReportSummary.fromJson(json),
        revision: revision,
        readOnly: DocumentReadOnly.fromJson(json['read_only']),
        sheets: [
          for (final entry in sheets)
            switch (entry) {
              {'sheet': final int number, 'name': final String name} => (
                number: number,
                name: name,
              ),
              _ => throw const FormatException("Not a sheet's name."),
            },
        ],
        sheetsLocked: json['sheets_locked'] == true,
        sheet: Sheet.fromJson(sheet),
      ),
    _ => throw const FormatException('Not a workbook.'),
  };
}

/// What becomes of a workbook's sheets, one change at a time and written at once: a deletion moves
/// the numbers of those behind it.
sealed class SheetChange {
  const SheetChange();

  Map<String, Object?> toJson();
}

/// An empty sheet behind all others.
final class AddSheet extends SheetChange {
  const AddSheet(this.name);

  final String name;

  @override
  Map<String, Object?> toJson() => {'type': 'add', 'name': name};
}

final class RenameSheet extends SheetChange {
  const RenameSheet(this.sheet, this.name);

  final int sheet;
  final String name;

  @override
  Map<String, Object?> toJson() => {
    'type': 'rename',
    'sheet': sheet,
    'name': name,
  };
}

final class DeleteSheet extends SheetChange {
  const DeleteSheet(this.sheet);

  final int sheet;

  @override
  Map<String, Object?> toJson() => {'type': 'delete', 'sheet': sheet};
}

final _notInSheetNames = RegExp(r'[\[\]:*?/\\\x00-\x1F\x7F]');

/// Why a sheet can't be called [name] beside the [others], as the text's key of the server's own
/// refusal, which alone knows the hidden sheets; null when it can.
String? sheetNameProblem(String name, Iterable<String> others) {
  if (name.trim().isEmpty ||
      name.length > 31 ||
      name.contains(_notInSheetNames) ||
      name.startsWith("'") ||
      name.endsWith("'") ||
      name.toLowerCase() == 'history') {
    return 'errors.sheet_name_invalid';
  }
  final lower = name.toLowerCase();
  return others.any((other) => other.toLowerCase() == lower)
      ? 'errors.sheet_name_taken'
      : null;
}

/// Everything a save changes in a workbook.
class WorkbookChanges {
  const WorkbookChanges({
    this.cells = const [],
    this.sizes = const [],
    this.merges = const [],
    this.rules = const [],
  });

  final List<CellChange> cells;
  final List<SizeChange> sizes;
  final List<MergeChange> merges;
  final List<RulesChange> rules;

  Map<String, Object?> toJson() => {
    'changes': [for (final change in cells) change.toJson()],
    if (sizes.isNotEmpty)
      'sizes': [
        for (final (:sheet, :line, :first, :last, :size) in sizes)
          {
            'sheet': sheet,
            'line': line.name,
            'first': first,
            'last': last,
            'size': size,
          },
      ],
    if (merges.isNotEmpty)
      'merges': [
        for (final (:sheet, :merge, :split) in merges)
          {
            'sheet': sheet,
            'merge': [for (final area in merge) '$area'],
            'split': [for (final area in split) '$area'],
          },
      ],
    if (rules.isNotEmpty)
      'rules': [
        for (final (:sheet, :rules) in rules)
          {
            'sheet': sheet,
            'rules': [
              for (final (:id, :changed) in rules)
                {'id': ?id, 'content': ?changed?.toJson()},
            ],
          },
      ],
  };
}

/// What to change in one cell: its [value], when not null, and what [look] names.
class CellChange {
  const CellChange(this.sheet, this.place, {this.value, this.look = const {}});

  final int sheet;
  final Place place;
  final CellValue? value;

  /// As [CellLook.changesFrom] writes it.
  final Map<String, Object?> look;

  Map<String, Object?> toJson() => {
    'sheet': sheet,
    'cell': placeName(place),
    'value': ?value?.toJson(),
    ...look,
  };
}

enum SheetLines { rows, columns }

/// A size for the rows, in points, or columns, in characters, from [first] to [last]; null for the
/// default.
typedef SizeChange = ({
  int sheet,
  SheetLines line,
  int first,
  int last,
  double? size,
});

typedef MergeChange = ({int sheet, List<Area> merge, List<Area> split});

/// All rules a sheet has from now on, in their order, each with what it has become; null when it
/// stays as it is.
typedef RulesChange = ({
  int sheet,
  List<({int? id, RuleContent? changed})> rules,
});
