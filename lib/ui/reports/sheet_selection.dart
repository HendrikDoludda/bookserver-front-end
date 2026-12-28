import 'package:bookserver/data/workbook.dart';
import 'package:flutter/foundation.dart';

/// Whether single cells are selected, or whole rows or columns.
enum SelectionKind { cells, rows, columns, all }

/// The cells selected in a sheet: a rectangle that never cuts through a merged area.
@immutable
class SheetSelection {
  const SheetSelection._(this.active, this.extent, this.kind, this.area);

  /// From the cell [active], which the typing goes to, to the one at [extent].
  factory SheetSelection(
    Place active, {
    Place? extent,
    SelectionKind kind = SelectionKind.cells,
    List<Area> merged = const [],
  }) {
    final to = extent ?? active;
    var area = Area(active, active).around(Area(to, to));
    area = switch (kind) {
      SelectionKind.cells => area,
      SelectionKind.rows => Area(
        (row: area.first.row, column: 1),
        (row: area.last.row, column: lastPlace.column),
      ),
      SelectionKind.columns => Area(
        (row: 1, column: area.first.column),
        (row: lastPlace.row, column: area.last.column),
      ),
      SelectionKind.all => const Area((row: 1, column: 1), lastPlace),
    };
    // Taking one area in can make it touch another.
    for (var grows = true; grows;) {
      grows = false;
      for (final other in merged) {
        if (area.meets(other) && !area.holds(other)) {
          area = area.around(other);
          grows = true;
        }
      }
    }
    return SheetSelection._(active, to, kind, area);
  }

  final Place active;

  /// Where the last drag or Shift with an arrow has come to.
  final Place extent;
  final SelectionKind kind;
  final Area area;

  /// Its cells as far as the sheet is used, [lastUsed] being its last cell: whole rows and columns
  /// have more than any save takes.
  Area within(Place lastUsed) {
    final toRow = kind == SelectionKind.columns || kind == SelectionKind.all;
    final toColumn = kind == SelectionKind.rows || kind == SelectionKind.all;
    return Area(area.first, (
      row: toRow ? lastUsed.row : area.last.row,
      column: toColumn ? lastUsed.column : area.last.column,
    ));
  }

  bool hasRow(int row) =>
      kind != SelectionKind.columns &&
      area.first.row <= row &&
      row <= area.last.row;

  bool hasColumn(int column) =>
      kind != SelectionKind.rows &&
      area.first.column <= column &&
      column <= area.last.column;

  @override
  bool operator ==(Object other) =>
      other is SheetSelection &&
      other.active == active &&
      other.extent == extent &&
      other.kind == kind &&
      other.area == area;

  @override
  int get hashCode => Object.hash(active, extent, kind, area);
}
