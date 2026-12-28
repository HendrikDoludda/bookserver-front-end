import 'dart:async';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/sheet_rules.dart';
import 'package:bookserver/data/sheet_text.dart';
import 'package:bookserver/data/workbook.dart';
import 'package:bookserver/data/workbook_edits.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/manage/confirm_delete.dart';
import 'package:bookserver/ui/reports/document_frame.dart';
import 'package:bookserver/ui/reports/sheet_borders.dart';
import 'package:bookserver/ui/reports/sheet_grid.dart';
import 'package:bookserver/ui/reports/sheet_layout.dart';
import 'package:bookserver/ui/reports/sheet_rules.dart';
import 'package:bookserver/ui/reports/sheet_selection.dart';
import 'package:bookserver/ui/reports/sheet_toolbar.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// An Excel file, one sheet at a time. A cell's content is typed in the line above the grid.
class SheetScreen extends DocumentScreen {
  const SheetScreen({super.key, required super.reports, required super.report});

  @override
  State<SheetScreen> createState() => _SheetScreenState();
}

class _SheetScreenState extends DocumentScreenState<SheetScreen, Workbook> {
  final _line = TextEditingController();
  final _lineFocus = FocusNode();
  final _gridFocus = FocusNode();
  final _selected = ValueNotifier(SheetSelection((row: 1, column: 1)));

  /// Null until the workbook is open, as is [_layout].
  WorkbookEdits? _edits;
  SheetLayout? _layout;

  /// What the line held when its cell was selected.
  var _untouched = '';

  /// Why what is typed can't go into the cell, as a text's key.
  String? _lineProblem;

  /// Why the last change to the selected cells wasn't made, as a text's key.
  String? _refusal;

  /// Whether typing began in the grid, where Enter then returns to.
  var _fromGrid = false;

  /// Whether another sheet is on its way.
  var _turning = false;

  String get _language => CatalogScope.of(context).language;
  SheetText get _text => SheetText.of(_language);
  Sheet get _sheet => _edits!.sheet;
  Place get _active => _selected.value.active;
  CellFormat get _format => _edits!.contentAt(_active).look.format;
  bool get _typed => _line.text != _untouched;

  @override
  void initState() {
    super.initState();
    _line.addListener(_lineChanged);
  }

  @override
  void dispose() {
    _edits?.dispose();
    _line.dispose();
    _lineFocus.dispose();
    _gridFocus.dispose();
    _selected.dispose();
    super.dispose();
  }

  @override
  Future<Workbook> fetch() async {
    final sheet = _edits?.sheet.number;
    final language = _language;
    try {
      return await widget.reports.workbook(
        widget.report.id,
        sheet: sheet,
        language: language,
      );
    } on ApiException catch (error) {
      // The sheet that was shown may be gone from the file.
      if (sheet == null || error.status != 404) {
        rethrow;
      }
      return widget.reports.workbook(widget.report.id, language: language);
    }
  }

  @override
  void show(Workbook document) {
    final old = _edits;
    final keeps = old?.sheet.number == document.sheet.number;
    _edits = WorkbookEdits(document.sheet)..addListener(_changed);
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
    _arrive(keeps ? _active : (row: 1, column: 1));
  }

  SheetSelection _selection(
    Place place, {
    Place? extent,
    SelectionKind kind = SelectionKind.cells,
  }) => SheetSelection(
    kind == SelectionKind.cells
        ? _edits!.mergedAt(place)?.first ?? place
        : place,
    extent: extent,
    kind: kind,
    merged: _edits!.merged,
  );

  /// Selects [place] on the sheet just come.
  void _arrive(Place place) {
    _layout = null;
    _selected.value = _selection(place);
    _fillLine();
  }

  SheetLayout _layoutFor(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final layout = _layout;
    return layout != null &&
            identical(layout.edits, _edits) &&
            layout.shape == _edits!.shape &&
            layout.scale == scale
        ? layout
        : _layout = SheetLayout(
            _sheet,
            edits: _edits,
            text: _text,
            scale: scale,
          );
  }

  void _changed() {
    markUnsaved(_typed || (_edits?.isNotEmpty ?? false));
    if (mounted && _layout != null && _layout!.shape != _edits?.shape) {
      setState(() {});
    }
  }

  void _lineChanged() {
    if (_lineProblem != null) {
      setState(() => _lineProblem = null);
    }
    _changed();
  }

  /// Puts what the selected cell holds into the line.
  void _fillLine() {
    _lineProblem = null;
    _refusal = null;
    _untouched = _text.write(_edits!.contentAt(_active).value, _format);
    _line.value = TextEditingValue(
      text: _untouched,
      selection: TextSelection.collapsed(offset: _untouched.length),
    );
  }

  /// Puts what is typed into the selected cell; false when it can't stand there.
  bool _enter() {
    if (!_typed) {
      return true;
    }
    final value = _text.read(_line.text, _format);
    final problem = value is FormulaCell ? formulaProblem(value.formula) : null;
    if (problem != null) {
      setState(
        () => _lineProblem = switch (problem) {
          FormulaProblem.semicolon => 'reports.sheet_formula_semicolon',
          FormulaProblem.open => 'reports.sheet_formula_open',
        },
      );
      _lineFocus.requestFocus();
      return false;
    }
    final edits = _edits!;
    final now = edits.contentAt(_active);
    // A date and a percentage bring a format of their own, which one chosen before would outdo.
    final brings =
        value is DateCell && now.look.format != CellFormat.date ||
        value is NumberCell && value.percent;
    final made = edits.changeAll(
      _active,
      cells: {
        _active: now.copyWith(
          value: value,
          look: brings
              ? now.look.withNumbersOf(_sheet.cellAt(_active).look)
              : null,
        ),
      },
    );
    if (!made) {
      setState(() => _lineProblem = 'reports.sheet_too_many');
      return false;
    }
    setState(_fillLine);
    _changed();
    return true;
  }

  void _giveUp() {
    setState(_fillLine);
    _changed();
  }

  bool _select(
    Place place, {
    Place? extent,
    SelectionKind kind = SelectionKind.cells,
  }) {
    final selection = _selection(place, extent: extent, kind: kind);
    if (selection == _selected.value) {
      return true;
    }
    if (selection.active != _active && !_enter()) {
      return false;
    }
    final moves = selection.active != _active;
    _selected.value = selection;
    setState(() {
      _refusal = null;
      if (moves) {
        _fillLine();
      }
    });
    return true;
  }

  bool _move({int down = 0, int right = 0}) =>
      _select(_layout!.step(_active, down: down, right: right));

  /// Moves the end of what is selected.
  void _stretch({int down = 0, int right = 0}) {
    final now = _selected.value;
    _select(
      now.active,
      extent: _layout!.step(now.extent, down: down, right: right),
      kind: now.kind,
    );
  }

  void _selectAll() => _select((row: 1, column: 1), kind: SelectionKind.all);

  /// After Enter or Tab in the line: on to the next cell, in the grid or here, where the typing
  /// began.
  void _next({int down = 0, int right = 0}) {
    if (!_enter()) {
      return;
    }
    _move(down: down, right: right);
    if (_fromGrid) {
      _gridFocus.requestFocus();
    } else {
      _line.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _line.text.length,
      );
    }
  }

  @override
  bool readyToSave() => !_turning && _enter();

  @override
  Future<(Workbook, VoidCallback)> store(Workbook document) async {
    final edits = _edits!;
    final sent = edits.send();
    final Workbook saved;
    try {
      saved = await widget.reports.saveWorkbook(
        widget.report.id,
        basedOn: document.revision,
        changes: sent,
        sheet: edits.sheet.number,
        language: _language,
      );
    } on Exception {
      if (mounted) {
        edits.notSaved();
      }
      rethrow;
    }
    return (
      saved,
      () {
        final typed = _typed;
        edits.saved(saved.sheet);
        if (!typed) {
          _fillLine();
        }
        _changed();
      },
    );
  }

  /// Shows the sheet of the number [sheet], with [place] selected.
  Future<void> _turn(int sheet, [Place place = (row: 1, column: 1)]) async {
    if (_turning || saving || !_enter()) {
      return;
    }
    if (sheet == _sheet.number) {
      _select(place);
      return;
    }
    setState(() => _turning = true);
    try {
      final book = await widget.reports.workbook(
        widget.report.id,
        sheet: sheet,
        language: _language,
      );
      if (!mounted) {
        return;
      }
      if (book.revision == document!.revision) {
        setState(() {
          _edits!.sheet = book.sheet;
          _arrive(place);
        });
      } else if (_edits!.isEmpty) {
        take(book);
      } else {
        // As a save would be told: the changes here are to what the file no longer is.
        showProblem(const ApiException(409, 'report_changed'));
      }
    } on Exception catch (error) {
      if (mounted) {
        showProblem(error);
      }
    } finally {
      if (mounted) {
        setState(() => _turning = false);
      }
    }
  }

  void _step(({int sheet, Place place})? Function() undoOrRedo) {
    if (!_enter()) {
      return;
    }
    if (undoOrRedo() case final at?) {
      setState(_fillLine);
      unawaited(_turn(at.sheet, at.place));
    }
  }

  /// The selected cells a change is made to; null, saying why, when there are too many.
  Area? _changeable() {
    if (!_enter()) {
      return null;
    }
    final area = _selected.value.within(_edits!.lastUsed);
    if (area.rowCount * area.columnCount > WorkbookEdits.most) {
      setState(() => _refusal = 'reports.sheet_too_many');
      return null;
    }
    final isPivot = _sheet.locked.any(
      (locked) => locked.$2 == CellLock.pivot && locked.$1.meets(area),
    );
    if (isPivot) {
      setState(() => _refusal = 'reports.sheet_locked_pivot');
      return null;
    }
    return area;
  }

  /// Makes the changes as one step, or says why not.
  void _change({
    Map<Place, CellContent> cells = const {},
    Map<LineKey, double?> sizes = const {},
    List<Area>? merged,
    List<SheetRule>? rules,
  }) {
    final made = _edits!.changeAll(
      _active,
      cells: cells,
      sizes: sizes,
      merged: merged,
      rules: rules,
    );
    setState(() {
      _fillLine();
      if (!made) {
        _refusal = 'reports.sheet_too_many';
      }
    });
  }

  void _dress(CellLook Function(CellLook) change) {
    final area = _changeable();
    if (area == null) {
      return;
    }
    final edits = _edits!;
    final merged = edits.merged.where(area.meets).toList();
    _change(
      cells: {
        for (final place in area.places)
          // What a merged area covers isn't seen.
          if (!merged.any((it) => it.contains(place) && it.first != place))
            place: switch (edits.contentAt(place)) {
              final now => now.copyWith(look: change(now.look)),
            },
      },
    );
  }

  void _drawLines(BorderChoice choice, LineWidth width) {
    if (_changeable() case final area?) {
      _change(cells: bordered(_edits!, area, choice, width));
    }
  }

  /// Empties the selected cells, or none if one of them can't be.
  void _empty() {
    if (!_enter()) {
      return;
    }
    final edits = _edits!;
    final area = _selected.value.area;
    for (final (locked, why) in _sheet.locked) {
      if (locked.meets(area)) {
        setState(() => _refusal = _lockText(why));
        return;
      }
    }
    _change(
      cells: {
        for (final place in edits.places)
          if (area.contains(place))
            place: edits.contentAt(place).copyWith(value: const EmptyCell()),
      },
    );
  }

  /// The merged areas in what is selected.
  List<Area> get _split =>
      _edits!.merged.where(_selected.value.area.holds).toList();

  /// Whether the merge button would merge: a merged area alone is split.
  bool get _merges =>
      !_split.any((area) => area == _selected.value.area) &&
      (_split.isEmpty || !_selected.value.area.isOneCell);

  String? get _mergeProblem {
    final area = _selected.value.area;
    if (!_merges) {
      return null;
    }
    if (area.isOneCell) {
      return 'reports.sheet_merge_one';
    }
    return _sheet.tables.any(area.meets) ||
            _sheet.locked.any((locked) => locked.$1.meets(area))
        ? 'reports.sheet_merge_blocked'
        : null;
  }

  Future<void> _mergeOrSplit() async {
    if (!_enter()) {
      return;
    }
    final edits = _edits!;
    final split = _split;
    final others = edits.merged.where((area) => !split.contains(area));
    if (!_merges) {
      _change(merged: others.toList());
      return;
    }
    final area = _selected.value.within(edits.lastUsed);
    if (area.isOneCell) {
      return;
    }
    final lost = {
      for (final place in edits.places)
        if (area.contains(place) && place != area.first)
          if (edits.contentAt(place) case final now
              when now.value is! EmptyCell)
            place: now.copyWith(value: const EmptyCell()),
    };
    if (lost.isNotEmpty &&
        !await confirmDelete(
          context,
          titleKey: 'reports.sheet_merge_question',
          explanationKey: 'reports.sheet_merge_explanation',
          confirmKey: 'reports.sheet_merge',
        )) {
      return;
    }
    if (!mounted || !identical(edits, _edits)) {
      return;
    }
    _change(cells: lost, merged: [...others, area]);
    _selected.value = _selection(area.first);
    setState(_fillLine);
    _gridFocus.requestFocus();
  }

  Future<void> _showRules({required bool canChange}) async {
    if (!_enter()) {
      return;
    }
    await showSheetRules(
      context,
      edits: _edits!,
      text: _text,
      selected: _selected.value.area,
      onChanged: canChange ? (rules) => _change(rules: rules) : null,
    );
    if (mounted) {
      _gridFocus.requestFocus();
    }
  }

  /// Gives [line] the [size] on the screen, and with it every other whole one selected.
  void _resize(LineKey line, double size) {
    if (!_enter()) {
      return;
    }
    final layout = _layout!;
    final selection = _selected.value;
    final isRow = line.line == SheetLines.rows;
    bool isIn(int number) =>
        selection.kind != SelectionKind.cells &&
        (isRow ? selection.hasRow(number) : selection.hasColumn(number));
    final numbers = isIn(line.number)
        ? (isRow ? layout.rows : layout.columns).numbers.where(isIn)
        : [line.number];
    final exact = isRow ? layout.pointsIn(size) : layout.charactersIn(size);
    final rounded = (exact * 100).round() / 100;
    _change(
      sizes: {
        for (final number in numbers)
          (line: line.line, number: number): rounded,
      },
    );
  }

  /// Why nothing can be typed into the active cell, as a text's key.
  String? get _locked => _sheet.protected
      ? 'reports.sheet_protected'
      : switch (_sheet.lockAt(_active)) {
          final why? => _lockText(why),
          null => null,
        };

  static String _lockText(CellLock why) => switch (why) {
    CellLock.array => 'reports.sheet_locked_array',
    CellLock.table => 'reports.sheet_locked_table',
    CellLock.pivot => 'reports.sheet_locked_pivot',
  };

  KeyEventResult _gridKey(
    KeyEvent event, {
    required bool canEdit,
    required bool canType,
  }) {
    if (event is KeyUpEvent) {
      return KeyEventResult.ignored;
    }
    final keys = HardwareKeyboard.instance;
    final (key, shift) = (event.logicalKey, keys.isShiftPressed);
    final edits = _edits!;
    if (keys.isControlPressed || keys.isMetaPressed) {
      final active = edits.contentAt(_active).look;
      final action = switch (key) {
        LogicalKeyboardKey.keyZ when shift => () => _step(edits.redo),
        LogicalKeyboardKey.keyZ => () => _step(edits.undo),
        LogicalKeyboardKey.keyY => () => _step(edits.redo),
        LogicalKeyboardKey.keyA => _selectAll,
        LogicalKeyboardKey.keyB when canEdit => () => _dress(
          (look) => look.copyWith(bold: !active.bold),
        ),
        LogicalKeyboardKey.keyI when canEdit => () => _dress(
          (look) => look.copyWith(italic: !active.italic),
        ),
        LogicalKeyboardKey.keyU when canEdit => () => _dress(
          (look) => look.copyWith(underline: !active.underline),
        ),
        _ => null,
      };
      // AltGr is Control and Alt on Windows: `@` in German.
      if (action != null && !keys.isAltPressed) {
        action();
        return KeyEventResult.handled;
      }
      if (!keys.isAltPressed) {
        return KeyEventResult.ignored;
      }
    }
    final back = shift ? -1 : 1;
    final go = shift ? _stretch : _move;
    switch (key) {
      case LogicalKeyboardKey.arrowDown:
        go(down: 1);
      case LogicalKeyboardKey.arrowUp:
        go(down: -1);
      case LogicalKeyboardKey.arrowRight:
        go(right: 1);
      case LogicalKeyboardKey.arrowLeft:
        go(right: -1);
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        _move(down: back);
      case LogicalKeyboardKey.tab:
        _move(right: back);
      case LogicalKeyboardKey.f2 when canType:
        _fromGrid = true;
        _lineFocus.requestFocus();
      case LogicalKeyboardKey.delete || LogicalKeyboardKey.backspace
          when canEdit:
        _empty();
      default:
        final typed = event.character;
        if (!canType ||
            typed == null ||
            typed.isEmpty ||
            typed.codeUnitAt(0) < 0x20 ||
            typed.codeUnitAt(0) == 0x7F) {
          return KeyEventResult.ignored;
        }
        _fromGrid = true;
        _line.value = TextEditingValue(
          text: typed,
          selection: TextSelection.collapsed(offset: typed.length),
        );
        _lineFocus.requestFocus();
    }
    return KeyEventResult.handled;
  }

  KeyEventResult _lineKey(KeyEvent event) {
    if (event is KeyUpEvent) {
      return KeyEventResult.ignored;
    }
    switch (event.logicalKey) {
      case LogicalKeyboardKey.tab:
        _next(right: HardwareKeyboard.instance.isShiftPressed ? -1 : 1);
      case LogicalKeyboardKey.escape:
        _giveUp();
        _gridFocus.requestFocus();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget buildContent(
    BuildContext context,
    Workbook document, {
    required bool canEdit,
  }) {
    final edits = _edits!;
    final layout = _layoutFor(context);
    final locked = _locked;
    final canChange = canEdit && !_sheet.protected && !_turning;
    final canType = canChange && locked == null;
    return SafeArea(
      top: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (canEdit) _toolbar(context, edits, canChange: canChange),
          _contentLine(context, edits, locked, canType: canType),
          if (_turning) const LinearProgressIndicator(),
          Expanded(
            child: Focus(
              focusNode: _gridFocus,
              autofocus: true,
              onKeyEvent: (_, event) =>
                  _gridKey(event, canEdit: canChange, canType: canType),
              child: SheetGrid(
                layout: layout,
                edits: edits,
                text: _text,
                selected: _selected,
                onSelect: (from, to, kind) {
                  final selects = _select(from, extent: to, kind: kind);
                  if (selects) {
                    _gridFocus.requestFocus();
                  }
                  return selects;
                },
                onResize: canChange ? _resize : null,
              ),
            ),
          ),
          if (document.sheets.length > 1) _tabs(document),
        ],
      ),
    );
  }

  Widget _toolbar(
    BuildContext context,
    WorkbookEdits edits, {
    required bool canChange,
  }) => ListenableBuilder(
    listenable: Listenable.merge([edits, _selected]),
    builder: (context, _) {
      final canDress = canChange && _sheet.lockAt(_active) != CellLock.pivot;
      // Back to the grid, where the arrows and shortcuts work.
      void then(VoidCallback act) {
        act();
        _gridFocus.requestFocus();
      }

      return SheetToolbar(
        look: edits.contentAt(_active).look,
        defaultSize: _sheet.defaultSize,
        merges: _merges,
        mergeProblem: _mergeProblem,
        onUndo: edits.canUndo && !_turning
            ? () => then(() => _step(edits.undo))
            : null,
        onRedo: edits.canRedo && !_turning
            ? () => then(() => _step(edits.redo))
            : null,
        onLook: canDress ? (change) => then(() => _dress(change)) : null,
        onBorders: canDress
            ? (choice, width) => then(() => _drawLines(choice, width))
            : null,
        onMerge: canChange ? () => unawaited(_mergeOrSplit()) : null,
        // A save numbers the rules anew, which would lose one being edited meanwhile.
        onRules: _turning || saving
            ? null
            : () => unawaited(_showRules(canChange: canChange)),
      );
    },
  );

  Widget _contentLine(
    BuildContext context,
    WorkbookEdits edits,
    String? locked, {
    required bool canType,
  }) => Padding(
    padding: const EdgeInsets.fromLTRB(
      Spacing.medium,
      Spacing.small,
      Spacing.medium,
      Spacing.small,
    ),
    child: ListenableBuilder(
      listenable: Listenable.merge([edits, _line]),
      builder: (context, _) {
        final place = _active;
        final waits =
            edits.contentAt(place).value is FormulaCell &&
            (edits.changesValues || _sheet.cellAt(place).outdated);
        final help = locked ?? (waits ? 'reports.sheet_outdated' : null);
        final problem = _lineProblem ?? _refusal;
        return Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: (_, event) => _lineKey(event),
          child: TextField(
            controller: _line,
            focusNode: _lineFocus,
            readOnly: !canType,
            minLines: 1,
            maxLines: 4,
            // With a text's keyboard, not one for several lines, Enter goes on to the next cell.
            keyboardType: TextInputType.text,
            textInputAction: TextInputAction.next,
            // Otherwise the first letter typed in the grid would be selected, and lost to the next.
            selectAllOnFocus: false,
            autocorrect: false,
            enableSuggestions: false,
            inputFormatters: [LengthLimitingTextInputFormatter(32767)],
            decoration: InputDecoration(
              labelText: context.t('reports.sheet_content', {
                'cell': placeName(place),
              }),
              floatingLabelBehavior: FloatingLabelBehavior.always,
              border: const OutlineInputBorder(),
              isDense: true,
              helperText: help == null ? null : context.t(help),
              helperMaxLines: 3,
              errorText: problem == null ? null : context.t(problem),
              errorMaxLines: 3,
              suffixIcon: !_typed
                  ? null
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.close),
                          tooltip: context.t('manage.cancel'),
                          onPressed: _giveUp,
                        ),
                        IconButton(
                          icon: const Icon(Icons.check),
                          tooltip: context.t('reports.sheet_accept'),
                          onPressed: _enter,
                        ),
                      ],
                    ),
            ),
            onTap: () => _fromGrid = false,
            onEditingComplete: () => _next(down: 1),
          ),
        );
      },
    ),
  );

  Widget _tabs(Workbook document) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.all(Spacing.small),
    child: Row(
      spacing: Spacing.small,
      children: [
        for (final sheet in document.sheets)
          ChoiceChip(
            label: Text(sheet.name),
            selected: sheet.number == _sheet.number,
            onSelected: _turning || saving
                ? null
                : (_) => unawaited(_turn(sheet.number)),
          ),
      ],
    ),
  );
}
