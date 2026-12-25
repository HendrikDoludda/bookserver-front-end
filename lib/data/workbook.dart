import 'package:bookserver/data/reports_api.dart';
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

/// How cells look. The colours are opaque ARGB values; null is the default.
class CellLook {
  const CellLook({
    this.bold = false,
    this.italic = false,
    this.color,
    this.fill,
    this.align,
    this.format = CellFormat.number,
  });

  final bool bold;
  final bool italic;
  final int? color;
  final int? fill;

  /// Null when it follows from the value.
  final CellAlign? align;
  final CellFormat format;

  static CellLook fromJson(Object? json) => switch (json) {
    final Map<String, Object?> look => CellLook(
      bold: look['bold'] == true,
      italic: look['italic'] == true,
      color: _color(look['color']),
      fill: _color(look['fill']),
      align: CellAlign.values.asNameMap()[look['align']],
      format: CellFormat.fromJson(look['format']),
    ),
    _ => throw const FormatException("Not a cell's look."),
  };

  static int? _color(Object? json) => json is String && json.length == 7
      ? switch (int.tryParse(json.substring(1), radix: 16)) {
          final rgb? => 0xFF000000 | rgb,
          null => null,
        }
      : null;
}

/// A cell as the file has it.
class SheetCell {
  const SheetCell({
    this.value = const EmptyCell(),
    this.shown = '',
    this.look = const CellLook(),
    this.numeric = false,
    this.outdated = false,
  });

  final CellValue value;

  /// Its text in the sheet, in the format it has.
  final String shown;
  final CellLook look;

  /// Whether [shown] is a number, which stands at the right.
  final bool numeric;

  /// Whether its result has yet to be worked out by a program that calculates.
  final bool outdated;
}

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
    this.columns = const [],
    this.rows = const [],
    this.merged = const [],
    this.locked = const [],
    this.cells = const {},
  });

  final int number;

  /// Its author locked it: it can only be read.
  final bool protected;

  /// How many rows and columns stay in place as it scrolls.
  final int frozenRows;
  final int frozenColumns;
  final double? defaultWidth;
  final List<SheetColumns> columns;
  final List<SheetRow> rows;

  /// Areas shown as the one cell at their top left.
  final List<Area> merged;
  final List<(Area, CellLock)> locked;
  final Map<Place, SheetCell> cells;

  SheetCell cellAt(Place place) => cells[place] ?? const SheetCell();

  Area? mergedAt(Place place) {
    for (final area in merged) {
      if (area.contains(place)) {
        return area;
      }
    }
    return null;
  }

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
        cells: Map.fromEntries([for (final cell in cells) _cell(cell, known)]),
      );
    }
    throw const FormatException('Not a sheet.');
  }

  static MapEntry<Place, SheetCell> _cell(Object? json, List<CellLook> looks) =>
      switch (json) {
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
                  json['shown'] as String? ??
                  (held is TextCell ? held.text : ''),
              look: looks[look],
              numeric: json['numeric'] == true,
              outdated: json['outdated'] == true,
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
    required this.sheet,
  });

  @override
  final ReportSummary summary;
  final int revision;
  @override
  final DocumentReadOnly? readOnly;

  /// The sheets to be seen, by their numbers; a hidden one's number is missing.
  final List<({int number, String name})> sheets;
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
        sheet: Sheet.fromJson(sheet),
      ),
    _ => throw const FormatException('Not a workbook.'),
  };
}

/// What to change in one cell; null stays.
class CellChange {
  const CellChange(
    this.sheet,
    this.place, {
    this.value,
    this.bold,
    this.italic,
  });

  final int sheet;
  final Place place;
  final CellValue? value;
  final bool? bold;
  final bool? italic;

  Map<String, Object?> toJson() => {
    'sheet': sheet,
    'cell': placeName(place),
    'value': ?value?.toJson(),
    'bold': ?bold,
    'italic': ?italic,
  };
}
