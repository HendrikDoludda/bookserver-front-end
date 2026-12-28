import 'dart:async';
import 'dart:math';

import 'package:bookserver/data/sheet_text.dart';
import 'package:bookserver/data/workbook.dart';
import 'package:bookserver/data/workbook_edits.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/reports/sheet_borders.dart';
import 'package:bookserver/ui/reports/sheet_layout.dart';
import 'package:bookserver/ui/reports/sheet_selection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:two_dimensional_scrollables/two_dimensional_scrollables.dart';

/// The cells of a sheet, its changes included, with the end of what is [selected] kept in view.
class SheetGrid extends StatefulWidget {
  const SheetGrid({
    super.key,
    required this.layout,
    required this.edits,
    required this.text,
    required this.selected,
    required this.onSelect,
    this.onResize,
  });

  final SheetLayout layout;
  final WorkbookEdits edits;
  final SheetText text;
  final ValueListenable<SheetSelection> selected;

  /// Selects from the first place on to the second, the same for a single cell, row or column.
  /// Answers whether it could: something typed may have to be put right first.
  final bool Function(Place from, Place to, SelectionKind kind) onSelect;

  /// Gives a row or a column another size on the screen; null while it can't have one.
  final void Function(LineKey line, double size)? onResize;

  @override
  State<SheetGrid> createState() => _SheetGridState();
}

class _SheetGridState extends State<SheetGrid> {
  final _down = ScrollController();
  final _across = ScrollController();
  var _frozen = (rows: 0, columns: 0);
  var _room = Size.zero;

  /// Where a drag over cells began, and what it selects; null while there is none.
  ({Place from, SelectionKind kind})? _drag;
  var _pointer = Offset.zero;

  /// Scrolls on while a drag is held at an edge.
  Timer? _onward;

  /// The row or column being resized, its index and its size so far.
  final _resizing = ValueNotifier<({LineKey line, int index, double size})?>(
    null,
  );

  /// From how many rows on the table works them out as they come: all at once would take seconds
  /// for a sheet with a cell at its very end.
  static const _manyRows = 20000;

  /// How near the edge a drag scrolls on, how often and how far.
  static const _edge = 20.0;
  static const _pace = Duration(milliseconds: 50);
  static const _stride = 24.0;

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
    _onward?.cancel();
    _down.dispose();
    _across.dispose();
    _resizing.dispose();
    super.dispose();
  }

  void _reveal() {
    final layout = widget.layout;
    final SheetSelection(extent: place, :kind) = widget.selected.value;
    // A drag brings its own place into view.
    if (_drag != null || kind == SelectionKind.all) {
      return;
    }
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

    if (kind != SelectionKind.columns) {
      scroll(
        _down,
        index: layout.rows.indexFrom(place.row),
        frozen: _frozen.rows,
        header: layout.headerHeight,
        start: layout.rows.start,
        count: layout.rows.numbers.length,
      );
    }
    if (kind != SelectionKind.rows) {
      scroll(
        _across,
        index: layout.columns.indexFrom(place.column),
        frozen: _frozen.columns,
        header: layout.headerWidth,
        start: layout.columns.start,
        count: layout.columns.numbers.length,
      );
    }
  }

  static double _scrolled(ScrollController controller) =>
      controller.hasClients ? controller.position.pixels : 0;

  /// The cell at [at] in the grid, the nearest one shown when there is none, and whether that is on
  /// the header above or at the left.
  ({Place place, bool onColumns, bool onRows}) _placeAt(Offset at) {
    final layout = widget.layout;
    int index(
      SheetLine line,
      ScrollController controller, {
      required double at,
      required double room,
      required int frozen,
    }) {
      final inside = at.clamp(0.0, max(0.0, room - 1)).toDouble();
      final isFrozen = inside < line.start(frozen);
      return line.indexAt(inside + (isFrozen ? 0 : _scrolled(controller)));
    }

    final row = index(
      layout.rows,
      _down,
      at: at.dy - layout.headerHeight,
      room: _room.height - layout.headerHeight,
      frozen: _frozen.rows,
    );
    final column = index(
      layout.columns,
      _across,
      at: at.dx - layout.headerWidth,
      room: _room.width - layout.headerWidth,
      frozen: _frozen.columns,
    );
    return (
      place: (
        row: layout.rows.numbers[row],
        column: layout.columns.numbers[column],
      ),
      onColumns: at.dy < layout.headerHeight,
      onRows: at.dx < layout.headerWidth,
    );
  }

  void _dragFrom(Offset at) {
    final (:place, :onColumns, :onRows) = _placeAt(at);
    final kind = switch ((onColumns, onRows)) {
      (true, true) => SelectionKind.all,
      (true, false) => SelectionKind.columns,
      (false, true) => SelectionKind.rows,
      (false, false) => SelectionKind.cells,
    };
    _drag = (from: place, kind: kind);
    if (!widget.onSelect(place, place, kind)) {
      _drag = null;
    }
  }

  void _dragTo(Offset at) {
    _pointer = at;
    final drag = _drag;
    if (drag == null) {
      return;
    }
    widget.onSelect(drag.from, _placeAt(at).place, drag.kind);
    if (_pull() == Offset.zero) {
      _onward?.cancel();
      _onward = null;
    } else {
      _onward ??= Timer.periodic(_pace, (_) => _scrollOn());
    }
  }

  void _dragEnd() {
    _drag = null;
    _onward?.cancel();
    _onward = null;
  }

  /// Which way a drag held at an edge scrolls.
  Offset _pull() {
    final layout = widget.layout;
    double along(double at, double from, double to) => at < from + _edge
        ? -_stride
        : at > to - _edge
        ? _stride
        : 0;
    final kind = _drag?.kind;
    return Offset(
      kind == SelectionKind.rows
          ? 0
          : along(
              _pointer.dx,
              layout.headerWidth + layout.columns.start(_frozen.columns),
              _room.width,
            ),
      kind == SelectionKind.columns
          ? 0
          : along(
              _pointer.dy,
              layout.headerHeight + layout.rows.start(_frozen.rows),
              _room.height,
            ),
    );
  }

  void _scrollOn() {
    void by(ScrollController controller, double stride) {
      if (stride == 0 || !controller.hasClients) {
        return;
      }
      final position = controller.position;
      controller.jumpTo(
        (position.pixels + stride)
            .clamp(0.0, max(0.0, position.maxScrollExtent))
            .toDouble(),
      );
    }

    final pull = _pull();
    by(_across, pull.dx);
    by(_down, pull.dy);
    if (_drag case final drag?) {
      widget.onSelect(drag.from, _placeAt(_pointer).place, drag.kind);
    }
  }

  void _tapped(Place place, SelectionKind kind) {
    final now = widget.selected.value;
    final extends_ =
        HardwareKeyboard.instance.isShiftPressed && kind != SelectionKind.all;
    widget.onSelect(extends_ ? now.active : place, place, kind);
  }

  void _resizeTo(double size) {
    final (:line, :index, size: _) = _resizing.value!;
    final layout = widget.layout;
    final most = switch (line.line) {
      SheetLines.rows => layout.heightOf(SheetLayout.mostPoints),
      SheetLines.columns => layout.widthOf(SheetLayout.mostCharacters),
    };
    _resizing.value = (
      line: line,
      index: index,
      size: size.clamp(12 * layout.scale, most).toDouble(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final layout = widget.layout;
    final (rows, columns) = (layout.rows, layout.columns);
    final changes = Listenable.merge([widget.edits, widget.selected]);
    return LayoutBuilder(
      builder: (context, room) {
        _room = room.biggest;
        _frozen = layout.frozenIn(room.maxWidth, room.maxHeight);
        final rowCount = rows.numbers.length + 1;
        final table = TableView.builder(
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
        return Stack(
          children: [
            RawGestureDetector(
              gestures: {
                PanGestureRecognizer:
                    GestureRecognizerFactoryWithHandlers<PanGestureRecognizer>(
                      // A finger's drag scrolls.
                      () => PanGestureRecognizer(
                        supportedDevices: {PointerDeviceKind.mouse},
                      ),
                      (pan) => pan
                        ..dragStartBehavior = DragStartBehavior.down
                        ..onStart = ((at) => _dragFrom(at.localPosition))
                        ..onUpdate = ((at) => _dragTo(at.localPosition))
                        ..onEnd = ((_) => _dragEnd())
                        ..onCancel = _dragEnd,
                    ),
                LongPressGestureRecognizer:
                    GestureRecognizerFactoryWithHandlers<
                      LongPressGestureRecognizer
                    >(
                      () => LongPressGestureRecognizer(
                        supportedDevices: {
                          PointerDeviceKind.touch,
                          PointerDeviceKind.stylus,
                        },
                      ),
                      (press) => press
                        ..onLongPressStart = ((at) {
                          unawaited(HapticFeedback.selectionClick());
                          _dragFrom(at.localPosition);
                        })
                        ..onLongPressMoveUpdate = ((at) =>
                            _dragTo(at.localPosition))
                        ..onLongPressEnd = ((_) => _dragEnd())
                        ..onLongPressCancel = _dragEnd,
                    ),
              },
              child: table,
            ),
            _resizeLine(),
          ],
        );
      },
    );
  }

  /// Where the edge of the row or column being resized would come to stand.
  Widget _resizeLine() => ValueListenableBuilder(
    valueListenable: _resizing,
    builder: (context, resizing, _) {
      if (resizing == null) {
        return const SizedBox.shrink();
      }
      final layout = widget.layout;
      final (:line, :index, :size) = resizing;
      final color = Theme.of(context).colorScheme.primary;
      return switch (line.line) {
        SheetLines.columns => Positioned(
          top: 0,
          bottom: 0,
          left:
              layout.headerWidth +
              layout.columns.start(index) +
              size -
              (index < _frozen.columns ? 0 : _scrolled(_across)),
          child: IgnorePointer(child: Container(width: 2, color: color)),
        ),
        SheetLines.rows => Positioned(
          left: 0,
          right: 0,
          top:
              layout.headerHeight +
              layout.rows.start(index) +
              size -
              (index < _frozen.rows ? 0 : _scrolled(_down)),
          child: IgnorePointer(child: Container(height: 2, color: color)),
        ),
      };
    },
  );

  Widget _header(BuildContext context, TableVicinity at, Listenable changes) {
    final layout = widget.layout;
    final row = at.row == 0 ? null : layout.rows.numbers[at.row - 1];
    final column = at.column == 0
        ? null
        : layout.columns.numbers[at.column - 1];
    final colors = Theme.of(context).colorScheme;
    final place = (row: row ?? 1, column: column ?? 1);
    final kind = switch ((row, column)) {
      (null, null) => SelectionKind.all,
      (null, _) => SelectionKind.columns,
      _ => SelectionKind.rows,
    };
    return ListenableBuilder(
      listenable: changes,
      builder: (context, _) {
        final selected = widget.selected.value;
        final area = selected.area;
        final here = row != null
            ? area.first.row <= row && row <= area.last.row
            : column != null &&
                  area.first.column <= column &&
                  column <= area.last.column;
        final isWhole = row != null
            ? selected.hasRow(row) && selected.kind != SelectionKind.cells
            : column != null &&
                  selected.hasColumn(column) &&
                  selected.kind != SelectionKind.cells;
        final name = row != null
            ? '$row'
            : column != null
            ? columnName(column)
            : '';
        final header = Semantics(
          button: true,
          selected: isWhole,
          label: name.isEmpty ? context.t('reports.sheet_select_all') : name,
          excludeSemantics: true,
          onTap: () => _tapped(place, kind),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _tapped(place, kind),
            child: Container(
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: isWhole
                    ? colors.primaryContainer
                    : here
                    ? colors.secondaryContainer
                    : colors.surfaceContainerHigh,
                border: _lines(colors),
              ),
              child: Text(
                name,
                maxLines: 1,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: isWhole
                      ? colors.onPrimaryContainer
                      : here
                      ? colors.onSecondaryContainer
                      : null,
                ),
              ),
            ),
          ),
        );
        final onResize = widget.onResize;
        if (onResize == null || kind == SelectionKind.all) {
          return header;
        }
        final index = (row == null ? at.column : at.row) - 1;
        final LineKey line = row == null
            ? (line: SheetLines.columns, number: column!)
            : (line: SheetLines.rows, number: row);
        return Stack(
          fit: StackFit.expand,
          children: [
            header,
            _ResizeHandle(
              line: line.line,
              forFingers: isWhole,
              onStart: () => _resizing.value = (
                line: line,
                index: index,
                size: (row == null ? layout.columns : layout.rows).size(index),
              ),
              onMoved: (moved) => _resizeTo(
                (row == null ? layout.columns : layout.rows).size(index) +
                    moved,
              ),
              onDone: () {
                final size = _resizing.value?.size;
                _resizing.value = null;
                if (size != null) {
                  onResize(line, size);
                }
              },
              onCancel: () => _resizing.value = null,
            ),
          ],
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
    final area = widget.edits.mergedAt(place);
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
      selected: widget.selected.value,
      blank: blank,
      onTap: () => _tapped(place, SelectionKind.cells),
    ),
  );
}

/// The edge of a header that is dragged to resize its row or column: narrow for a mouse, and wide
/// with a grip [forFingers], who would otherwise hit it while scrolling.
class _ResizeHandle extends StatefulWidget {
  const _ResizeHandle({
    required this.line,
    required this.forFingers,
    required this.onStart,
    required this.onMoved,
    required this.onDone,
    required this.onCancel,
  });

  final SheetLines line;
  final bool forFingers;
  final VoidCallback onStart;

  /// How far the drag has come from its start.
  final ValueChanged<double> onMoved;
  final VoidCallback onDone;
  final VoidCallback onCancel;

  @override
  State<_ResizeHandle> createState() => _ResizeHandleState();
}

class _ResizeHandleState extends State<_ResizeHandle> {
  var _moved = 0.0;

  void _start(DragStartDetails _) {
    _moved = 0;
    widget.onStart();
  }

  void _move(DragUpdateDetails details) {
    _moved += details.primaryDelta!;
    widget.onMoved(_moved);
  }

  @override
  Widget build(BuildContext context) {
    final isColumn = widget.line == SheetLines.columns;
    final wide = widget.forFingers ? 24.0 : 6.0;
    final grip = Theme.of(context).colorScheme.primary;
    return Align(
      alignment: isColumn ? Alignment.centerRight : Alignment.bottomCenter,
      child: SizedBox(
        width: isColumn ? wide : double.infinity,
        height: isColumn ? double.infinity : min(wide, 14),
        // A tap goes on to the header underneath, which a selected row's handle half covers.
        child: MouseRegion(
          opaque: false,
          cursor: isColumn
              ? SystemMouseCursors.resizeColumn
              : SystemMouseCursors.resizeRow,
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            supportedDevices: widget.forFingers
                ? null
                : const {PointerDeviceKind.mouse},
            dragStartBehavior: DragStartBehavior.down,
            onHorizontalDragStart: isColumn ? _start : null,
            onHorizontalDragUpdate: isColumn ? _move : null,
            onHorizontalDragEnd: isColumn ? (_) => widget.onDone() : null,
            onHorizontalDragCancel: isColumn ? widget.onCancel : null,
            onVerticalDragStart: isColumn ? null : _start,
            onVerticalDragUpdate: isColumn ? null : _move,
            onVerticalDragEnd: isColumn ? null : (_) => widget.onDone(),
            onVerticalDragCancel: isColumn ? null : widget.onCancel,
            child: !widget.forFingers
                ? null
                : IgnorePointer(
                    child: Align(
                      alignment: isColumn
                          ? const Alignment(0.6, 0)
                          : const Alignment(0, 0.6),
                      child: Container(
                        width: isColumn ? 3 : 20,
                        height: isColumn ? 16 : 3,
                        color: grip,
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

class _CellView extends StatelessWidget {
  const _CellView({
    required this.place,
    required this.edits,
    required this.text,
    required this.selected,
    required this.blank,
    required this.onTap,
  });

  final Place place;
  final WorkbookEdits edits;
  final SheetText text;
  final SheetSelection selected;
  final bool blank;
  final VoidCallback onTap;

  /// What the cell shows, and whether only a save can tell how it really looks.
  (String, bool) _shown(CellContent content) {
    final cell = edits.sheet.cellAt(place);
    final look = content.look.numberLook;
    final typed = edits.changedAt(place);
    if (look != null && look != cell.look.numberLook) {
      final shown = text.showIn(content.value, look);
      if (shown != null && content.value is! FormulaCell) {
        return (shown, false);
      }
      return (
        typed ? text.show(content.value, content.look.format) : cell.shown,
        true,
      );
    }
    if (!typed) {
      return (cell.shown, false);
    }
    final exact = look == null ? null : text.showIn(content.value, look);
    return (exact ?? text.show(content.value, content.look.format), false);
  }

  @override
  Widget build(BuildContext context) {
    final cell = edits.sheet.cellAt(place);
    final content = edits.contentAt(place);
    final (:look, :isFilled) = edits.ruledAt(place);
    final changed = edits.changedAt(place);
    final isFormula = content.value is FormulaCell;
    final waits = isFormula && (changed || cell.outdated);
    final (shown, isRough) = _shown(content);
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
    var fill = colorInFile(look.fill);
    if (isFilled && edits.changesValues) {
      // The rule may no longer be true of the cell.
      fill = Color.alphaBlend(
        fill!.withValues(alpha: 0.4),
        colorInFile(content.look.fill) ?? colors.surface,
      );
    }
    final behind = fill ?? colors.surface;
    final color = readableOn(
      behind,
      wanted: colorInFile(look.color),
      usual: fill == null ? colors.onSurface : null,
    );
    final isSelected = selected.area.contains(place);
    final style = theme.textTheme.bodyMedium;
    return Semantics(
      label: '${placeName(place)} $shown',
      selected: isSelected,
      button: true,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: CustomPaint(
          foregroundPainter: _LinesPainter(
            linesAround(edits, edits.mergedAt(place) ?? Area(place, place)),
            // A line is seen against the page beside the cell as much as against its fill.
            colorOf: (line) => readableOn(
              colors.surface,
              wanted: colorInFile(line.color),
              usual: colors.onSurface,
            ),
          ),
          child: Container(
            decoration: BoxDecoration(
              color: behind,
              border: _SheetGridState._lines(colors),
            ),
            foregroundDecoration: place == selected.active
                ? BoxDecoration(
                    border: Border.all(color: colors.primary, width: 2),
                  )
                : isSelected
                ? BoxDecoration(color: colors.primary.withValues(alpha: 0.15))
                : null,
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
            alignment: Alignment(
              switch (align) {
                CellAlign.left => -1,
                CellAlign.center => 0,
                CellAlign.right => 1,
              },
              switch (look.vertical) {
                CellVertical.top => -1,
                CellVertical.center => 0,
                CellVertical.bottom => 1,
              },
            ),
            child: blank
                ? null
                : waits
                ? Tooltip(
                    message: context.t('reports.sheet_outdated'),
                    child: Icon(Icons.pending_outlined, size: 16, color: color),
                  )
                : Text(
                    shown,
                    softWrap: look.wrap,
                    maxLines: look.wrap ? null : 1,
                    overflow: look.wrap
                        ? TextOverflow.clip
                        : TextOverflow.ellipsis,
                    textAlign: switch (align) {
                      CellAlign.left => TextAlign.left,
                      CellAlign.center => TextAlign.center,
                      CellAlign.right => TextAlign.right,
                    },
                    style: style?.copyWith(
                      // What may no longer hold steps back.
                      color: isRough || isFormula && edits.changesValues
                          ? color.withValues(alpha: 0.5)
                          : color,
                      fontSize: switch (look.size) {
                        final size? =>
                          (style.fontSize ?? 14) *
                              size /
                              edits.sheet.defaultSize,
                        null => null,
                      },
                      fontWeight: look.bold ? FontWeight.bold : null,
                      fontStyle: look.italic ? FontStyle.italic : null,
                      decoration: look.underline || look.strikethrough
                          ? TextDecoration.combine([
                              if (look.underline) TextDecoration.underline,
                              if (look.strikethrough)
                                TextDecoration.lineThrough,
                            ])
                          : null,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

/// Draws a file's lines just inside a cell's edges.
class _LinesPainter extends CustomPainter {
  const _LinesPainter(this.lines, {required this.colorOf});

  final CellBorders lines;
  final Color Function(CellLine line) colorOf;

  @override
  void paint(Canvas canvas, Size size) {
    void draw(CellLine? line, Rect Function(double width) at) {
      if (line != null) {
        canvas.drawRect(
          at(switch (line.width) {
            LineWidth.thin => 1,
            LineWidth.medium => 2,
            LineWidth.thick => 3,
          }),
          Paint()..color = colorOf(line),
        );
      }
    }

    // The cell beside it draws the other half of a line they share; one at the sheet's edge, or
    // where a merged area is cut, has no other.
    draw(lines.left, (width) => Rect.fromLTWH(0, 0, width / 2, size.height));
    draw(lines.top, (width) => Rect.fromLTWH(0, 0, size.width, width / 2));
    draw(
      lines.right,
      (width) =>
          Rect.fromLTWH(size.width - width / 2, 0, width / 2, size.height),
    );
    draw(
      lines.bottom,
      (width) =>
          Rect.fromLTWH(0, size.height - width / 2, size.width, width / 2),
    );
  }

  @override
  bool shouldRepaint(_LinesPainter old) => true;
}

const _black = Color(0xFF000000);
const _white = Color(0xFFFFFFFF);

/// The colour a file has as [argb].
Color? colorInFile(int? argb) => argb == null ? null : Color(argb);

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
