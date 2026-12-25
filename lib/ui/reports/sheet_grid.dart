import 'dart:math';

import 'package:bookserver/data/sheet_text.dart';
import 'package:bookserver/data/workbook.dart';
import 'package:bookserver/data/workbook_edits.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/reports/sheet_layout.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:two_dimensional_scrollables/two_dimensional_scrollables.dart';

/// The cells of a sheet, its changes included, with the [selected] one kept in view.
class SheetGrid extends StatefulWidget {
  const SheetGrid({
    super.key,
    required this.layout,
    required this.edits,
    required this.text,
    required this.selected,
    required this.onSelect,
  });

  final SheetLayout layout;
  final WorkbookEdits edits;
  final SheetText text;
  final ValueListenable<Place> selected;
  final ValueChanged<Place> onSelect;

  @override
  State<SheetGrid> createState() => _SheetGridState();
}

class _SheetGridState extends State<SheetGrid> {
  final _down = ScrollController();
  final _across = ScrollController();
  var _frozen = (rows: 0, columns: 0);

  /// From how many rows on the table works them out as they come: all at once would take seconds
  /// for a sheet with a cell at its very end.
  static const _manyRows = 20000;

  @override
  void initState() {
    super.initState();
    widget.selected.addListener(_reveal);
  }

  @override
  void didUpdateWidget(SheetGrid old) {
    super.didUpdateWidget(old);
    if (old.selected != widget.selected) {
      old.selected.removeListener(_reveal);
      widget.selected.addListener(_reveal);
    }
    if (old.layout.sheet.number != widget.layout.sheet.number) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _reveal();
        }
      });
    }
  }

  @override
  void dispose() {
    widget.selected.removeListener(_reveal);
    _down.dispose();
    _across.dispose();
    super.dispose();
  }

  void _reveal() {
    final layout = widget.layout;
    final place = widget.selected.value;
    void scroll(
      ScrollController controller, {
      required int index,
      required int frozen,
      required double header,
      required double Function(int index) start,
      required int count,
    }) {
      if (!controller.hasClients || index < frozen || index >= count) {
        return;
      }
      final position = controller.position;
      final room = position.viewportDimension - header - start(frozen);
      final top = start(index) - start(frozen);
      final bottom = start(index + 1) - start(frozen);
      final to = top < position.pixels
          ? top
          : bottom > position.pixels + room
          ? min(top, bottom - room)
          : null;
      if (to != null) {
        controller.jumpTo(max(0, to));
      }
    }

    scroll(
      _down,
      index: layout.rows.indexFrom(place.row),
      frozen: _frozen.rows,
      header: layout.headerHeight,
      start: layout.rows.start,
      count: layout.rows.numbers.length,
    );
    scroll(
      _across,
      index: layout.columns.indexFrom(place.column),
      frozen: _frozen.columns,
      header: layout.headerWidth,
      start: layout.columns.start,
      count: layout.columns.numbers.length,
    );
  }

  @override
  Widget build(BuildContext context) {
    final layout = widget.layout;
    final (rows, columns) = (layout.rows, layout.columns);
    final changes = Listenable.merge([widget.edits, widget.selected]);
    return LayoutBuilder(
      builder: (context, room) {
        _frozen = layout.frozenIn(room.maxWidth, room.maxHeight);
        final rowCount = rows.numbers.length + 1;
        return TableView.builder(
          // Another sheet starts at its first cell.
          key: ValueKey(layout.sheet.number),
          verticalDetails: ScrollableDetails.vertical(controller: _down),
          horizontalDetails: ScrollableDetails.horizontal(controller: _across),
          diagonalDragBehavior: DiagonalDragBehavior.free,
          pinnedRowCount: _frozen.rows + 1,
          pinnedColumnCount: _frozen.columns + 1,
          rowCount: rowCount > _manyRows ? null : rowCount,
          columnCount: columns.numbers.length + 1,
          rowBuilder: (index) => index >= rowCount
              ? null
              : TableSpan(
                  extent: FixedTableSpanExtent(
                    index == 0 ? layout.headerHeight : rows.size(index - 1),
                  ),
                ),
          columnBuilder: (index) => TableSpan(
            extent: FixedTableSpanExtent(
              index == 0 ? layout.headerWidth : columns.size(index - 1),
            ),
          ),
          cellBuilder: (context, at) => at.row == 0 || at.column == 0
              ? TableViewCell(child: _header(context, at, changes))
              : _cell(at, changes),
        );
      },
    );
  }

  Widget _header(BuildContext context, TableVicinity at, Listenable changes) {
    final layout = widget.layout;
    final row = at.row == 0 ? null : layout.rows.numbers[at.row - 1];
    final column = at.column == 0
        ? null
        : layout.columns.numbers[at.column - 1];
    final colors = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: changes,
      builder: (context, _) {
        final selected = widget.selected.value;
        final here = selected.row == row || selected.column == column;
        return Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: here
                ? colors.secondaryContainer
                : colors.surfaceContainerHigh,
            border: _lines(colors),
          ),
          child: Text(
            row != null
                ? '$row'
                : column != null
                ? columnName(column)
                : '',
            maxLines: 1,
            style: Theme.of(context).textTheme.labelSmall
                ?.copyWith(color: here ? colors.onSecondaryContainer : null),
          ),
        );
      },
    );
  }

  static Border _lines(ColorScheme colors) => Border(
    right: BorderSide(color: colors.outlineVariant, width: 0.5),
    bottom: BorderSide(color: colors.outlineVariant, width: 0.5),
  );

  TableViewCell _cell(TableVicinity at, Listenable changes) {
    final layout = widget.layout;
    final place = (
      row: layout.rows.numbers[at.row - 1],
      column: layout.columns.numbers[at.column - 1],
    );
    final area = layout.sheet.mergedAt(place);
    if (area == null) {
      return TableViewCell(child: _content(place, changes, tall: false));
    }
    // The table can't merge across the edge of what stays in place: there an area is cut, and its
    // text stands in the first part.
    (int, int) span(List<int> numbers, int first, int last, int at, int cut) {
      bool within(int index) =>
          index >= 1 &&
          index <= numbers.length &&
          numbers[index - 1] >= first &&
          numbers[index - 1] <= last &&
          (index <= cut) == (at <= cut);
      var (from, to) = (at, at);
      while (within(from - 1)) {
        from--;
      }
      while (within(to + 1)) {
        to++;
      }
      return (from, to);
    }

    final (top, bottom) = span(
      layout.rows.numbers,
      area.first.row,
      area.last.row,
      at.row,
      _frozen.rows,
    );
    final (left, right) = span(
      layout.columns.numbers,
      area.first.column,
      area.last.column,
      at.column,
      _frozen.columns,
    );
    final isFirst =
        top == layout.rows.indexFrom(area.first.row) + 1 &&
        left == layout.columns.indexFrom(area.first.column) + 1;
    return TableViewCell(
      rowMergeStart: top,
      rowMergeSpan: bottom - top + 1,
      columnMergeStart: left,
      columnMergeSpan: right - left + 1,
      child: _content(area.first, changes, tall: bottom > top, blank: !isFirst),
    );
  }

  Widget _content(
    Place place,
    Listenable changes, {
    required bool tall,
    bool blank = false,
  }) => ListenableBuilder(
    listenable: changes,
    builder: (context, _) => _CellView(
      place: place,
      edits: widget.edits,
      text: widget.text,
      selected: widget.selected.value == place,
      wraps:
          tall ||
          (widget.layout.sheet.rows.isNotEmpty &&
              widget.layout.rows.size(
                    widget.layout.rows.indexFrom(place.row),
                  ) >=
                  widget.layout.headerHeight * 1.8),
      blank: blank,
      onTap: () => widget.onSelect(place),
    ),
  );
}

class _CellView extends StatelessWidget {
  const _CellView({
    required this.place,
    required this.edits,
    required this.text,
    required this.selected,
    required this.wraps,
    required this.blank,
    required this.onTap,
  });

  final Place place;
  final WorkbookEdits edits;
  final SheetText text;
  final bool selected;

  /// Whether there is room for more than a line.
  final bool wraps;
  final bool blank;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cell = edits.sheet.cellAt(place);
    final look = cell.look;
    final content = edits.contentAt(place);
    final changed = edits.changedAt(place);
    final isFormula = content.value is FormulaCell;
    final waits = isFormula && (changed || cell.outdated);
    final shown = changed ? text.show(content.value, look.format) : cell.shown;
    final align =
        look.align ??
        switch (content.value) {
          BoolCell() || ErrorCell() => CellAlign.center,
          NumberCell() || DateCell() => CellAlign.right,
          FormulaCell() when !changed && cell.numeric => CellAlign.right,
          _ => CellAlign.left,
        };
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final fill = _inFile(look.fill);
    final color = readableOn(
      fill ?? colors.surface,
      wanted: _inFile(look.color),
      usual: fill == null ? colors.onSurface : null,
    );
    return Semantics(
      label: '${placeName(place)} $shown',
      selected: selected,
      button: true,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            color: fill ?? colors.surface,
            border: _SheetGridState._lines(colors),
          ),
          foregroundDecoration: selected
              ? BoxDecoration(
                  border: Border.all(color: colors.primary, width: 2),
                )
              : null,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          alignment: switch (align) {
            CellAlign.left => Alignment.centerLeft,
            CellAlign.center => Alignment.center,
            CellAlign.right => Alignment.centerRight,
          },
          child: blank
              ? null
              : waits
              ? Tooltip(
                  message: context.t('reports.sheet_outdated'),
                  child: Icon(Icons.pending_outlined, size: 16, color: color),
                )
              : Text(
                  shown,
                  softWrap: wraps,
                  maxLines: wraps ? null : 1,
                  overflow: wraps ? TextOverflow.clip : TextOverflow.ellipsis,
                  textAlign: switch (align) {
                    CellAlign.left => TextAlign.left,
                    CellAlign.center => TextAlign.center,
                    CellAlign.right => TextAlign.right,
                  },
                  style: theme.textTheme.bodyMedium?.copyWith(
                    // A result that may no longer hold steps back.
                    color: isFormula && edits.changesValues
                        ? color.withValues(alpha: 0.5)
                        : color,
                    fontWeight: content.bold ? FontWeight.bold : null,
                    fontStyle: content.italic ? FontStyle.italic : null,
                  ),
                ),
        ),
      ),
    );
  }
}

const _black = Color(0xFF000000);
const _white = Color(0xFFFFFFFF);

Color? _inFile(int? argb) => argb == null ? null : Color(argb);

/// The colour for a text on [background]: the one [wanted] if it can be read there, else the
/// [usual], else black or white. A file's colours were chosen for white paper, not for dark mode.
Color readableOn(Color background, {Color? wanted, Color? usual}) {
  final behind = background.computeLuminance();
  double contrast(Color color) {
    final own = color.computeLuminance();
    return (max(own, behind) + 0.05) / (min(own, behind) + 0.05);
  }

  if (wanted != null && contrast(wanted) >= 3) {
    return wanted;
  }
  return usual ?? (contrast(_black) >= contrast(_white) ? _black : _white);
}
