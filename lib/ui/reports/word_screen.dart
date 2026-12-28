import 'dart:async';

import 'package:bookserver/data/word_document.dart';
import 'package:bookserver/data/word_table_edits.dart';
import 'package:bookserver/ui/reports/document_frame.dart';
import 'package:bookserver/ui/reports/word_looks.dart';
import 'package:bookserver/ui/reports/word_kept.dart';
import 'package:bookserver/ui/reports/word_table.dart';
import 'package:bookserver/ui/reports/word_table_panel.dart';
import 'package:bookserver/ui/reports/word_text.dart';
import 'package:bookserver/ui/reports/word_toolbar.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:fleather/fleather.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// How much of the height the panel takes where it stands below the text.
const _panelShare = 0.55;

/// A Word document to write in. The document's frame says when it is saved. A tapped cell of a
/// table is edited in a panel beside or below the text.
class WordScreen extends DocumentScreen {
  const WordScreen({super.key, required super.reports, required super.report});

  @override
  State<WordScreen> createState() => _WordScreenState();
}

class _WordScreenState extends DocumentScreenState<WordScreen, WordDocument> {
  final _focus = FocusNode();
  final _scroll = ScrollController();

  /// Null until the document is open.
  WordController? _editor;
  StreamSubscription<ParchmentChange>? _edits;

  /// The cells the panel is for; null while that is closed.
  final _selected = ValueNotifier<TableSelection?>(null);
  final _cellFocus = FocusNode();
  final _cellScroll = ScrollController();

  /// The text of the only cell selected.
  WordCellController? _cell;
  StreamSubscription<ParchmentChange>? _typing;

  @override
  void dispose() {
    unawaited(_edits?.cancel());
    unawaited(_typing?.cancel());
    _editor?.dispose();
    _cell?.dispose();
    _selected.dispose();
    _cellFocus.dispose();
    _cellScroll.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Future<WordDocument> fetch() => widget.reports.document(widget.report.id);

  @override
  void show(WordDocument document) {
    _select(null);
    _edit(document.blocks, document.styles);
  }

  /// Shows [blocks] in a new editor; the old one's undo steps no longer fit the document.
  void _edit(List<WordBlock> blocks, WordStyles styles) {
    unawaited(_edits?.cancel());
    final old = _editor;
    final editor = _editor = WordController(blocks, styles);
    _edits = editor.document.changes.listen((_) {
      markUnsaved(true);
      if (mounted && _selected.value != null) {
        setState(_follow);
      }
    });
    if (old != null) {
      final end = editor.document.length - 1;
      editor.updateSelection(
        TextSelection.collapsed(
          offset: old.selection.extentOffset.clamp(0, end),
        ),
      );
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
  }

  /// Opens the panel for [selection], or closes it for null, inside a `setState`.
  void _select(TableSelection? selection) {
    _selected.value = selection;
    _follow();
  }

  /// Brings the panel to what the document holds now, whose table an undo may have changed.
  void _follow() {
    final selection = _selected.value;
    final table = selection == null
        ? null
        : _editor!.tableOf(selection.table)?.$2;
    final range = table == null ? null : selectedIn(table, selection);
    if (range == null) {
      _selected.value = null;
      return _editCell(null);
    }
    final cells = table!.cellsIn(range);
    _editCell(cells.length == 1 ? cells.single.cell : null);
  }

  /// Puts the text of [cell] into the panel, unless it is there already.
  void _editCell(WordCell? cell) {
    final old = _cell;
    if (cell != null && old != null && old.number == cell.number) {
      final shown = cellBlocks(fromEditor(old.document, old.styles));
      if (listEquals(shown, cellBlocks(cell.blocks))) {
        return;
      }
    }
    if (cell == null && old == null) {
      return;
    }
    unawaited(_typing?.cancel());
    _typing = null;
    _cell = null;
    if (cell != null) {
      final editor = _cell = WordCellController(
        cell.blocks,
        _editor!.styles,
        number: cell.number,
        of: () => _editor!,
      );
      if (old?.number == cell.number) {
        editor.updateSelection(
          TextSelection.collapsed(
            offset: old!.selection.extentOffset.clamp(
              0,
              editor.document.length - 1,
            ),
          ),
        );
      }
      _typing = editor.document.changes.listen((_) => _typed(editor));
    }
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
  }

  /// Puts what [editor] holds into its cell in the document.
  void _typed(WordCellController editor) {
    final table = switch (_selected.value) {
      final selection? => _editor!.tableOf(selection.table)?.$2,
      null => null,
    };
    if (table?.placeOf(editor.number)?.cell case final cell?) {
      final blocks = cellBlocks(fromEditor(editor.document, editor.styles));
      _editor!.changeTable(table!.withCell(cell.copyWith(blocks: blocks)));
    }
  }

  void _tapCell(WordTable table, WordCell cell, {required bool isMore}) {
    final now = _selected.value;
    final first = isMore && now?.table == table.number
        ? now!.first
        : cell.number;
    setState(
      () => _select((table: table.number, first: first, last: cell.number)),
    );
    if (_cell != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _cellFocus.requestFocus();
        }
      });
    }
  }

  void _insertTable(WordDocument document, int rows, int columns) {
    final table = newTable(
      rows: rows,
      columns: columns,
      wide: document.textWidth,
    );
    _editor!.insertTable(table);
    _tapCell(table, table.cells.first, isMore: false);
  }

  @override
  Future<(WordDocument, VoidCallback)> store(WordDocument document) async {
    final editor = _editor!;
    final blocks = fromEditor(editor.document, editor.styles);
    final saved = await widget.reports.saveDocument(
      widget.report.id,
      basedOn: document.revision,
      blocks: blocks,
    );
    return (
      saved,
      () {
        final numbers = Renumbering(blocks);
        if (!numbers.changes(document.blocks)) {
          return;
        }
        final now = numbers.of(fromEditor(editor.document, editor.styles));
        _edit(now, saved.styles);
        if (_selected.value case (:final table, :final first, :final last)) {
          _selected.value = (
            table: numbers.ofTable(table),
            first: numbers.ofCell(table, first),
            last: numbers.ofCell(table, last),
          );
          // Its cell and what is kept in that have new numbers too.
          final cursor = _cell?.selection;
          _editCell(null);
          _follow();
          if (cursor != null) {
            _cell?.updateSelection(cursor);
          }
        }
      },
    );
  }

  @override
  Widget buildContent(
    BuildContext context,
    WordDocument document, {
    required bool canEdit,
  }) => LayoutBuilder(
    builder: (context, constraints) {
      final isBeside = constraints.maxWidth >= Breakpoints.sidebarBeside;
      final panel = _panel();
      return Flex(
        direction: isBeside ? Axis.horizontal : Axis.vertical,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Below the text there is room for one toolbar, that of the cell.
                if (canEdit && (isBeside || _cell == null))
                  WordToolbar(
                    editor: _editor!,
                    focus: _focus,
                    onTable: (rows, columns) =>
                        _insertTable(document, rows, columns),
                  ),
                Expanded(child: _text(context, _editor!, readOnly: !canEdit)),
              ],
            ),
          ),
          if (panel != null)
            SizedBox(
              width: isBeside ? Widths.sidePanel : null,
              height: isBeside || _cell == null
                  ? null
                  : constraints.maxHeight * _panelShare,
              child: panel,
            ),
        ],
      );
    },
  );

  Widget? _panel() {
    final selection = _selected.value;
    if (selection == null) {
      return null;
    }
    final table = _editor!.tableOf(selection.table)?.$2;
    final range = table == null ? null : selectedIn(table, selection);
    return range == null
        ? null
        : WordTablePanel(
            table: table!,
            range: range,
            cell: _cell,
            focus: _cellFocus,
            scroll: _cellScroll,
            onChanged: _editor!.changeTable,
            onDeleted: () => _editor!.deleteTable(table.number),
            onClosed: () => setState(() => _select(null)),
          );
  }

  Widget _text(
    BuildContext context,
    WordController editor, {
    required bool readOnly,
  }) => SafeArea(
    top: false,
    child: WordLooks(
      styles: editor.styles,
      child: FleatherEditor(
        key: ObjectKey(editor),
        controller: editor,
        focusNode: _focus,
        scrollController: _scroll,
        readOnly: readOnly,
        showCursor: !readOnly,
        expands: true,
        maxContentWidth: Widths.reading,
        padding: const EdgeInsets.all(Spacing.medium),
        embedBuilder: (context, node) {
          if (tableIn(node.value) case final table?) {
            return WordTableView(
              table: table,
              styles: editor.styles,
              selected: _selected,
              onTap: readOnly
                  ? null
                  : (cell, {required isMore}) =>
                        _tapCell(table, cell, isMore: isMore),
            );
          }
          return switch (keptIn(node.value)) {
            final kept? => WordKeptView(kept: kept, inline: node.value.inline),
            null => const SizedBox.shrink(),
          };
        },
      ),
    ),
  );
}
