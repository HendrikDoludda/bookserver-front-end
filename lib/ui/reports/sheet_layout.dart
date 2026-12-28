import 'dart:math';

import 'package:bookserver/data/sheet_text.dart';
import 'package:bookserver/data/workbook.dart';
import 'package:bookserver/data/workbook_edits.dart';

/// Where the rows and columns of [sheet], with what [edits] change, stand on the screen, sizes
/// times [scale]. Hidden ones are
/// left out: the table builds every cell in view, and hidden rows would all be in view at once.
class SheetLayout {
  SheetLayout(
    this.sheet, {
    WorkbookEdits? edits,
    SheetText text = const SheetText(german: false),
    this.scale = 1,
  }) : edits = edits ?? WorkbookEdits(sheet) {
    shape = this.edits.shape;
    final sizes = this.edits.sizes;
    double? sized(SheetLines line, int number, double? inFile) {
      final key = (line: line, number: number);
      return sizes.containsKey(key) ? sizes[key] : inFile;
    }

    var (lastRow, lastColumn) = (0, 0);
    for (final place in sheet.cells.keys) {
      lastRow = max(lastRow, place.row);
      lastColumn = max(lastColumn, place.column);
    }
    final columnCount = min(
      max(lastColumn + _spareColumns, 26),
      lastPlace.column,
    );
    final widths = <int, SheetColumns>{
      for (final entry in sheet.columns)
        for (
          var column = entry.first;
          column <= min(entry.last, columnCount);
          column++
        )
          column: entry,
    };
    columns = SheetLine(
      [
        for (var column = 1; column <= columnCount; column++)
          if (widths[column]?.hidden != true) column,
      ],
      (column) =>
          _width(sized(SheetLines.columns, column, widths[column]?.width)),
    );

    final heights = {for (final row in sheet.rows) row.row: row};
    final rowCount = min(lastRow + _spareRows, lastPlace.row);
    final fitting = _fitting(text);
    rows = SheetLine(
      [
        for (var row = 1; row <= rowCount; row++)
          if (heights[row]?.hidden != true) row,
      ],
      (row) => _height(
        sized(SheetLines.rows, row, heights[row]?.height) ?? fitting[row],
      ),
    );
  }

  /// How high the rows with larger or wrapped texts have to be, in points. Roughly: laying every
  /// text out would take seconds for a large sheet.
  Map<int, double> _fitting(SheetText text) {
    final heights = <int, double>{};
    final merged = edits.merged;
    for (final place in edits.places) {
      final CellContent(:value, :look) = edits.contentAt(place);
      final size = look.size ?? sheet.defaultSize;
      if (!look.wrap && size <= sheet.defaultSize ||
          merged.any((area) => area.contains(place))) {
        continue;
      }
      var lines = 1;
      if (look.wrap) {
        final index = columns.indexFrom(place.column);
        if (index == columns.numbers.length ||
            columns.numbers[index] != place.column) {
          continue;
        }
        final room = max(
          1.0,
          charactersIn(columns.size(index)) * sheet.defaultSize / size,
        );
        final shown = value is FormulaCell
            ? edits.resultAt(place).shown
            : edits.changedAt(place)
            ? text.show(value, look.format)
            : sheet.cellAt(place).shown;
        lines = 0;
        for (final part in shown.split('\n')) {
          lines += max(1, (part.length / room).ceil());
        }
      }
      final points = min(mostPoints, max(15.0, lines * size * 15 / 11));
      if (points > (heights[place.row] ?? 15)) {
        heights[place.row] = points;
      }
    }
    return heights;
  }

  /// Room to write in, below the last cell and beside it.
  static const _spareRows = 100;
  static const _spareColumns = 10;

  static const _rowHeight = 28.0;

  /// Excel's own limits.
  static const mostPoints = 409.5;
  static const mostCharacters = 255.0;

  final Sheet sheet;
  final WorkbookEdits edits;

  /// That of [edits] when this was made.
  late final int shape;
  final double scale;
  late final SheetLine rows;
  late final SheetLine columns;

  double get headerHeight => _rowHeight * scale;
  double get headerWidth =>
      (16 + 9.0 * '${rows.numbers.lastOrNull ?? 0}'.length) * scale;

  // Taller than Excel's 15 points, for a fingertip.
  double _height(double? points) =>
      (points == null ? _rowHeight : points * _rowHeight / 15) * scale;

  double _width(double? characters) =>
      ((characters ?? sheet.defaultWidth ?? 8.43) * 8 + 5) * scale;

  double widthOf(double characters) => _width(characters);
  double heightOf(double points) => _height(points);

  /// The width in characters of a column [size] wide on the screen.
  double charactersIn(double size) => (size / scale - 5) / 8;

  /// The height in points of a row [size] high on the screen.
  double pointsIn(double size) => size / scale * 15 / _rowHeight;

  /// The rows and columns to keep in place in a view of [width] by [height]: none when they would
  /// leave little room to scroll the rest.
  ({int rows, int columns}) frozenIn(double width, double height) {
    int fitting(SheetLine line, int count, double room) {
      final shown = line.indexFrom(count + 1);
      return line.start(shown) <= room ? shown : 0;
    }

    return (
      rows: fitting(rows, sheet.frozenRows, height * 0.6 - headerHeight),
      columns: fitting(columns, sheet.frozenColumns, width * 0.6 - headerWidth),
    );
  }

  /// The cell that stands for [place]: a merged area's is its first.
  Place rootOf(Place place) => edits.mergedAt(place)?.first ?? place;

  /// The cell [down] rows and [right] columns from the one at [from], as far as the sheet is shown.
  Place step(Place from, {int down = 0, int right = 0}) {
    final area = edits.mergedAt(from) ?? Area(from, from);
    int move(SheetLine line, int first, int last, int by) {
      if (by == 0 || line.numbers.isEmpty) {
        return first;
      }
      final index = by > 0
          ? line.indexFrom(last + 1) + by - 1
          : line.indexFrom(first) + by;
      return line.numbers[index.clamp(0, line.numbers.length - 1)];
    }

    return rootOf((
      row: move(rows, area.first.row, area.last.row, down),
      column: move(columns, area.first.column, area.last.column, right),
    ));
  }
}

/// The rows or the columns shown, by their [numbers] in the sheet.
class SheetLine {
  SheetLine(this.numbers, double Function(int number) size)
    : _starts = List.filled(numbers.length + 1, 0) {
    for (final (index, number) in numbers.indexed) {
      _starts[index + 1] = _starts[index] + size(number);
    }
  }

  final List<int> numbers;
  final List<double> _starts;

  double start(int index) => _starts[index];
  double size(int index) => _starts[index + 1] - _starts[index];

  /// The index of the one that [offset] falls on, from the start of the first; the nearest when
  /// none does.
  int indexAt(double offset) {
    var (low, high) = (0, max(0, numbers.length - 1));
    while (low < high) {
      final middle = (low + high) ~/ 2;
      if (_starts[middle + 1] <= offset) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }

  /// The index of [number], or of the first one shown after it.
  int indexFrom(int number) {
    var (low, high) = (0, numbers.length);
    while (low < high) {
      final middle = (low + high) ~/ 2;
      if (numbers[middle] < number) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }
}
