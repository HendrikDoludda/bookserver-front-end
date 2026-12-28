import 'package:bookserver/data/workbook.dart';
import 'package:bookserver/data/workbook_edits.dart';

enum BorderChoice { none, all, outline, bottom }

/// The cells to change so that [area] gets the lines of [choice] in [width]. A line between two
/// cells can be stored in either: the one beside the area loses its own there, or it would still
/// show after a line was taken away.
Map<Place, CellContent> bordered(
  WorkbookEdits edits,
  Area area,
  BorderChoice choice,
  LineWidth width,
) {
  final changed = <Place, CellContent>{};
  CellBorders of(Place place) =>
      (changed[place] ?? edits.contentAt(place)).look.borders;
  void put(Place place, CellBorders borders) {
    final content = changed[place] ?? edits.contentAt(place);
    if (content.look.borders != borders) {
      changed[place] = content.copyWith(
        look: content.look.copyWith(borders: borders),
      );
    }
  }

  CellLine? line(CellLine? old) =>
      choice == BorderChoice.none ? null : (width: width, color: old?.color);
  final merged = edits.merged.where(area.meets).toList();
  for (final place in area.places) {
    final old = of(place);
    final own = merged.where((area) => area.contains(place)).firstOrNull;
    // Within a merged area there is nothing to draw a line between.
    final cell = own ?? Area(place, place);
    bool gets({
      required bool atEdge,
      required bool atCell,
      bool below = false,
    }) => switch (choice) {
      BorderChoice.none => true,
      BorderChoice.all => atCell,
      BorderChoice.outline => atEdge,
      BorderChoice.bottom => atEdge && below,
    };
    final left = gets(
      atEdge: place.column == area.first.column,
      atCell: place.column == cell.first.column,
    );
    final right = gets(
      atEdge: place.column == area.last.column,
      atCell: place.column == cell.last.column,
    );
    final top = gets(
      atEdge: place.row == area.first.row,
      atCell: place.row == cell.first.row,
    );
    final bottom = gets(
      atEdge: place.row == area.last.row,
      atCell: place.row == cell.last.row,
      below: true,
    );
    put(place, (
      left: left ? line(old.left) : old.left,
      right: right ? line(old.right) : old.right,
      top: top ? line(old.top) : old.top,
      bottom: bottom ? line(old.bottom) : old.bottom,
    ));

    void beside(int down, int across, CellBorders Function(CellBorders) less) {
      final next = (row: place.row + down, column: place.column + across);
      if (next.row < 1 ||
          next.column < 1 ||
          next.row > lastPlace.row ||
          next.column > lastPlace.column ||
          area.contains(next) ||
          edits.sheet.lockAt(next) == CellLock.pivot) {
        return;
      }
      put(next, less(of(next)));
    }

    if (left && place.column == area.first.column) {
      beside(0, -1, (it) {
        return (left: it.left, right: null, top: it.top, bottom: it.bottom);
      });
    }
    if (right && place.column == area.last.column) {
      beside(0, 1, (it) {
        return (left: null, right: it.right, top: it.top, bottom: it.bottom);
      });
    }
    if (top && place.row == area.first.row) {
      beside(-1, 0, (it) {
        return (left: it.left, right: it.right, top: it.top, bottom: null);
      });
    }
    if (bottom && place.row == area.last.row) {
      beside(1, 0, (it) {
        return (left: it.left, right: it.right, top: null, bottom: it.bottom);
      });
    }
  }
  return changed;
}

/// The lines to draw around [cell], a single one or a merged area: of its own and its neighbours'
/// at the same place, the thicker.
CellBorders linesAround(WorkbookEdits edits, Area cell) {
  CellBorders of(int row, int column) => row < 1 || column < 1
      ? noBorders
      : edits.contentAt((row: row, column: column)).look.borders;
  CellLine? thicker(CellLine? one, CellLine? other) =>
      one == null || other != null && other.width.index > one.width.index
      ? other
      : one;
  final (top, left) = (cell.first.row, cell.first.column);
  final (bottom, right) = (cell.last.row, cell.last.column);
  return (
    left: thicker(of(top, left).left, of(top, left - 1).right),
    top: thicker(of(top, left).top, of(top - 1, left).bottom),
    right: thicker(of(top, right).right, of(top, right + 1).left),
    bottom: thicker(of(bottom, left).bottom, of(bottom + 1, left).top),
  );
}
