import 'package:bookserver/data/word_document.dart';
import 'package:bookserver/data/word_table_edits.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/reports/office_colors.dart';
import 'package:bookserver/ui/reports/word_kept.dart';
import 'package:bookserver/ui/reports/word_looks.dart';
import 'package:bookserver/ui/reports/word_text.dart';
import 'package:bookserver/ui/reports/word_toolbar.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:fleather/fleather.dart';
import 'package:material_ui/material_ui.dart';

/// What is done with the cells selected in [table]: the text of one edited, the table's shape and
/// the cells' colour changed.
class WordTablePanel extends StatelessWidget {
  const WordTablePanel({
    super.key,
    required this.table,
    required this.range,
    required this.cell,
    required this.focus,
    required this.scroll,
    required this.onChanged,
    required this.onDeleted,
    required this.onClosed,
  });

  final WordTable table;
  final TableRange range;

  /// The text of the only cell selected; null while there are several.
  final WordCellController? cell;
  final FocusNode focus;
  final ScrollController scroll;
  final ValueChanged<WordTable> onChanged;
  final VoidCallback onDeleted;
  final VoidCallback onClosed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cell = this.cell;
    return Material(
      color: theme.colorScheme.surfaceContainer,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.only(start: Spacing.medium),
              child: _tools(context),
            ),
            if (cell == null)
              Padding(
                padding: const EdgeInsets.all(Spacing.medium),
                child: Text(context.t('reports.word_cells_explanation')),
              )
            else ...[
              WordToolbar(editor: cell, focus: focus),
              Expanded(child: _text(cell)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _tools(BuildContext context) {
    final places = table.cellsIn(range);
    final first = places.first;
    final fills = {for (final place in places) place.cell.fill};
    final fill = fills.length == 1 ? fills.single : null;
    final merged = table.merged(range);
    final split = places.length == 1 ? table.split(first) : null;
    return Row(
      children: [
        Expanded(
          child: Text(
            context.t(
              cell == null ? 'reports.word_cells' : 'reports.word_cell',
            ),
            style: Theme.of(context).textTheme.titleSmall,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        _shape(context),
        OfficeColorButton(
          icon: Icons.format_color_fill,
          tooltipKey: 'reports.sheet_fill',
          now: fill == WordLook.plain ? null : fill,
          onChosen: (color) =>
              onChanged(table.filled(range, color ?? WordLook.plain)),
        ),
        IconButton(
          icon: const Icon(Icons.call_merge),
          tooltip: context.t(
            merged == null ? 'reports.word_merge_one' : 'reports.sheet_merge',
          ),
          onPressed: merged == null ? null : () => onChanged(merged),
        ),
        IconButton(
          icon: const Icon(Icons.call_split),
          tooltip: context.t('reports.sheet_split'),
          onPressed: split == null ? null : () => onChanged(split),
        ),
        IconButton(
          icon: const Icon(Icons.close),
          tooltip: context.t('reports.word_cell_close'),
          onPressed: onClosed,
        ),
      ],
    );
  }

  /// The menu that adds and deletes rows and columns.
  Widget _shape(BuildContext context) => PopupMenuButton<VoidCallback>(
    icon: const Icon(Icons.table_rows_outlined),
    tooltip: context.t('reports.word_table_shape'),
    onSelected: (change) => change(),
    itemBuilder: (context) {
      final (:top, :left, :bottom, :right) = range;
      return [
        for (final (key, changed) in [
          ('reports.word_row_above', table.withRow(top, like: top)),
          ('reports.word_row_below', table.withRow(bottom + 1, like: bottom)),
          ('reports.word_column_left', table.withColumn(left, like: left)),
          (
            'reports.word_column_right',
            table.withColumn(right + 1, like: right),
          ),
          ('reports.word_row_delete', table.withoutRows(range)),
          ('reports.word_column_delete', table.withoutColumns(range)),
        ])
          PopupMenuItem(
            enabled: changed != null,
            value: changed == null ? null : () => onChanged(changed),
            child: Text(context.t(key)),
          ),
        PopupMenuItem(
          value: onDeleted,
          child: Text(context.t('reports.word_table_delete')),
        ),
      ];
    },
  );

  Widget _text(WordCellController cell) => Actions(
    // Fleather's shortcuts would undo in the cell alone, and leave the document as it is.
    actions: {
      UndoTextIntent: CallbackAction<UndoTextIntent>(
        onInvoke: (_) => cell.undo(),
      ),
      RedoTextIntent: CallbackAction<RedoTextIntent>(
        onInvoke: (_) => cell.redo(),
      ),
    },
    child: WordLooks(
      styles: cell.styles,
      child: FleatherEditor(
        key: ObjectKey(cell),
        controller: cell,
        focusNode: focus,
        scrollController: scroll,
        expands: true,
        padding: const EdgeInsets.all(Spacing.medium),
        embedBuilder: (context, node) => switch (keptIn(node.value)) {
          final kept? => WordKeptView(kept: kept, inline: node.value.inline),
          null => const SizedBox.shrink(),
        },
      ),
    ),
  );
}

/// The button that puts in a new table: its size is tapped on a small grid.
class NewTableButton extends StatefulWidget {
  const NewTableButton({super.key, required this.onChosen});

  final void Function(int rows, int columns) onChosen;

  @override
  State<NewTableButton> createState() => _NewTableButtonState();
}

class _NewTableButtonState extends State<NewTableButton> {
  // More are added in the table; so many still fit a phone's screen.
  static const _rows = 6;
  static const _columns = 6;

  final _menu = MenuController();
  (int, int) _over = (0, 0);

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return MenuAnchor(
      controller: _menu,
      onClose: () => setState(() => _over = (0, 0)),
      menuChildren: [
        Padding(
          padding: const EdgeInsets.all(Spacing.small),
          child: Column(
            children: [
              for (var row = 1; row <= _rows; row++)
                Row(
                  children: [
                    for (var column = 1; column <= _columns; column++)
                      Semantics(
                        button: true,
                        label: context.t('reports.word_table_size', {
                          'rows': row,
                          'columns': column,
                        }),
                        child: InkWell(
                          onHover: (isOver) =>
                              setState(() => _over = (row, column)),
                          onTap: () {
                            _menu.close();
                            widget.onChosen(row, column);
                          },
                          child: Container(
                            width: 40,
                            height: 40,
                            margin: const EdgeInsets.all(1),
                            decoration: BoxDecoration(
                              color: row <= _over.$1 && column <= _over.$2
                                  ? colors.primaryContainer
                                  : null,
                              border: Border.all(color: colors.outline),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              Padding(
                padding: const EdgeInsets.only(top: Spacing.small),
                child: Text(
                  _over == (0, 0)
                      ? context.t('reports.word_table_choose')
                      : context.t('reports.word_table_size', {
                          'rows': _over.$1,
                          'columns': _over.$2,
                        }),
                ),
              ),
            ],
          ),
        ),
      ],
      child: IconButton(
        icon: const Icon(Icons.table_chart_outlined),
        tooltip: context.t('reports.word_table'),
        onPressed: () => _menu.isOpen ? _menu.close() : _menu.open(),
      ),
    );
  }
}
