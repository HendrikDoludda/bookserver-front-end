import 'dart:math';

import 'package:bookserver/data/word_document.dart';
import 'package:bookserver/data/word_table_edits.dart';
import 'package:bookserver/ui/reports/office_colors.dart';
import 'package:bookserver/ui/reports/word_kept.dart';
import 'package:bookserver/ui/reports/word_looks.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// The cells selected in the table [table], from the one tapped first to the last, all by number.
typedef TableSelection = ({int table, int first, int last});

/// The rectangle [selection] stands for in [table]; null if that has none of its cells.
TableRange? selectedIn(WordTable table, TableSelection? selection) {
  if (selection == null || selection.table != table.number) {
    return null;
  }
  final first = table.placeOf(selection.first);
  return first == null
      ? null
      : table.rangeOf(first, table.placeOf(selection.last) ?? first);
}

/// Called for the [cell] tapped; [isMore] when it is to be selected with those before it.
typedef CellTap = void Function(WordCell cell, {required bool isMore});

/// A twentieth of a point on a screen of 96 pixels to the inch.
const _pixelsPerUnit = 96 / 72 / 20;

/// The narrowest a column is squeezed to before the table scrolls sideways: a short word fits.
const _narrowest = 64.0;

/// A table of a Word document, drawn as wide as in Word where there is room.
class WordTableView extends StatelessWidget {
  const WordTableView({
    super.key,
    required this.table,
    required this.styles,
    required this.selected,
    this.onTap,
  });

  final WordTable table;
  final WordStyles styles;
  final ValueListenable<TableSelection?> selected;

  /// Null where the table can only be read.
  final CellTap? onTap;

  double _widthIn(double room) {
    final own = table.columns.fold<double>(0, (sum, width) => sum + width);
    final wide = own * _pixelsPerUnit;
    return wide <= room
        ? wide
        : max(room, min(wide, table.columns.length * _narrowest));
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: _widthIn(constraints.maxWidth),
          child: ValueListenableBuilder(
            valueListenable: selected,
            builder: (context, selected, _) {
              final range = selectedIn(table, selected);
              final within = {
                if (range != null)
                  for (final place in table.cellsIn(range)) place.cell.number,
              };
              return _TableLayout(
                columns: table.columns,
                rowCount: table.rows.length,
                children: [
                  for (final place in table.placed)
                    _PlacedCell(
                      place: place,
                      child: _CellView(
                        place: place,
                        styles: styles,
                        isSelected: within.contains(place.cell.number),
                        onTap: onTap,
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    ),
  );
}

class _CellView extends StatelessWidget {
  const _CellView({
    required this.place,
    required this.styles,
    required this.isSelected,
    required this.onTap,
  });

  final PlacedCell place;
  final WordStyles styles;
  final bool isSelected;
  final CellTap? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final fill = switch (place.cell.fill) {
      WordLook.plain => null,
      final fill => colorInFile(fill),
    };
    final content = DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        color: isSelected ? colors.primary.withValues(alpha: 0.12) : null,
        border: isSelected
            ? Border.all(color: colors.primary, width: 2)
            : Border.all(color: colors.outline, width: 0.5),
      ),
      child: ColoredBox(
        color: fill ?? colors.surface,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: _lines(context, fill ?? colors.surface),
          ),
        ),
      ),
    );
    final onTap = this.onTap;
    if (onTap == null) {
      return content;
    }
    return Semantics(
      button: true,
      selected: isSelected,
      container: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onTap(
            place.cell,
            isMore: HardwareKeyboard.instance.isShiftPressed,
          ),
          onLongPress: () => onTap(place.cell, isMore: true),
          child: content,
        ),
      ),
    );
  }

  List<Widget> _lines(BuildContext context, Color behind) {
    final theme = Theme.of(context);
    // How many items of a numbered list went before, by their level.
    final counts = <int, int>{};
    final lines = <Widget>[];
    for (final block in place.cell.blocks) {
      switch (block) {
        case WordKept():
          lines.add(WordKeptView(kept: block, inline: false));
        case WordParagraph(:final list, :final spans):
          final style = styles.of(block.style);
          TextStyle drawn(WordLook look) =>
              WordLooks.styleFor(theme, look.over(style.look), behind: behind);
          final text = Text.rich(
            TextSpan(
              style: drawn(const WordLook()),
              children: [
                // Holds an empty line open.
                if (spans.isEmpty) const TextSpan(text: '\u200b'),
                for (final span in spans)
                  switch (span) {
                    WordText(:final text) => TextSpan(
                      text: text,
                      style: drawn(span),
                    ),
                    WordKept(kind: 'line_break') => const TextSpan(text: '\n'),
                    WordKept() => WidgetSpan(
                      child: WordKeptView(kept: span, inline: true),
                    ),
                  },
              ],
            ),
            textAlign: WordLooks.textAlignOf(block.align ?? style.align),
          );
          if (list == null) {
            counts.clear();
            lines.add(text);
            continue;
          }
          counts.removeWhere((level, _) => level > list.level);
          final number = counts.update(
            list.level,
            (count) => count + 1,
            ifAbsent: () => 1,
          );
          lines.add(
            Padding(
              padding: EdgeInsets.only(left: list.level * 16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  Text(
                    list.numbered ? '$number.' : '•',
                    style: drawn(const WordLook()),
                  ),
                  Expanded(child: text),
                ],
              ),
            ),
          );
        case WordTable():
          throw StateError('A table in a cell is only kept.');
      }
    }
    return lines;
  }
}

class _CellParentData extends ContainerBoxParentData<RenderBox> {
  PlacedCell? place;
}

class _PlacedCell extends ParentDataWidget<_CellParentData> {
  const _PlacedCell({required this.place, required super.child});

  final PlacedCell place;

  @override
  void applyParentData(RenderObject renderObject) {
    final data = renderObject.parentData! as _CellParentData;
    if (data.place != place) {
      data.place = place;
      renderObject.parent?.markNeedsLayout();
    }
  }

  @override
  Type get debugTypicalAncestorWidgetClass => _TableLayout;
}

/// Puts cells into the columns and rows they cover; Flutter's own table has no merged ones.
class _TableLayout extends MultiChildRenderObjectWidget {
  const _TableLayout({
    required this.columns,
    required this.rowCount,
    required super.children,
  });

  /// Their widths in relation to one another.
  final List<int> columns;
  final int rowCount;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderTable(columns, rowCount);

  @override
  void updateRenderObject(BuildContext context, _RenderTable renderObject) =>
      renderObject
        ..columns = columns
        ..rowCount = rowCount;
}

class _RenderTable extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _CellParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _CellParentData> {
  _RenderTable(this._columns, this._rowCount);

  List<int> _columns;
  set columns(List<int> columns) {
    if (!listEquals(columns, _columns)) {
      _columns = columns;
      markNeedsLayout();
    }
  }

  int _rowCount;
  set rowCount(int rowCount) {
    if (rowCount != _rowCount) {
      _rowCount = rowCount;
      markNeedsLayout();
    }
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _CellParentData) {
      child.parentData = _CellParentData();
    }
  }

  @override
  void performLayout() {
    final sum = _columns.fold<int>(0, (sum, width) => sum + width);
    final lefts = [0.0];
    for (final width in _columns) {
      lefts.add(lefts.last + constraints.maxWidth * width / sum);
    }
    final heights = List.filled(_rowCount, 0.0);
    final children = getChildrenAsList();
    double widthOf(PlacedCell place) =>
        lefts[place.column + place.cell.columns] - lefts[place.column];
    final high = <(PlacedCell, double)>[];
    for (final child in children) {
      final place = (child.parentData! as _CellParentData).place!;
      child.layout(
        BoxConstraints.tightFor(width: widthOf(place)),
        parentUsesSize: true,
      );
      if (place.cell.rows == 1) {
        heights[place.row] = max(heights[place.row], child.size.height);
      } else {
        high.add((place, child.size.height));
      }
    }
    // As in Word, the last row a merged cell covers makes the room its text still lacks.
    for (final (place, height) in high) {
      final last = place.row + place.cell.rows - 1;
      final above = heights
          .getRange(place.row, last)
          .fold<double>(0, (sum, height) => sum + height);
      heights[last] = max(heights[last], height - above);
    }
    final tops = [0.0];
    for (final height in heights) {
      tops.add(tops.last + height);
    }
    for (final child in children) {
      final data = child.parentData! as _CellParentData;
      final place = data.place!;
      child.layout(
        BoxConstraints.tightFor(
          width: widthOf(place),
          height: tops[place.row + place.cell.rows] - tops[place.row],
        ),
      );
      data.offset = Offset(lefts[place.column], tops[place.row]);
    }
    size = constraints.constrain(Size(lefts.last, tops.last));
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);
}
