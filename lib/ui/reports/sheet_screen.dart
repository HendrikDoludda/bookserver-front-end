import 'dart:async';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/sheet_text.dart';
import 'package:bookserver/data/workbook.dart';
import 'package:bookserver/data/workbook_edits.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/reports/document_frame.dart';
import 'package:bookserver/ui/reports/sheet_grid.dart';
import 'package:bookserver/ui/reports/sheet_layout.dart';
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
  final _selected = ValueNotifier<Place>((row: 1, column: 1));

  /// Null until the workbook is open, as is [_layout].
  WorkbookEdits? _edits;
  SheetLayout? _layout;

  /// What the line held when its cell was selected.
  var _untouched = '';

  /// Why what is typed can't go into the cell, as a text's key.
  String? _lineProblem;

  /// Whether typing began in the grid, where Enter then returns to.
  var _fromGrid = false;

  /// Whether another sheet is on its way.
  var _turning = false;

  String get _language => CatalogScope.of(context).language;
  SheetText get _text => SheetText.of(_language);
  Sheet get _sheet => _edits!.sheet;
  CellFormat get _format => _sheet.cellAt(_selected.value).look.format;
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
    _arrive(keeps ? _selected.value : (row: 1, column: 1));
  }

  /// Selects [place] on the sheet just come.
  void _arrive(Place place) {
    _layout = null;
    _selected.value = _sheet.mergedAt(place)?.first ?? place;
    _fillLine();
  }

  SheetLayout _layoutFor(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final layout = _layout;
    return layout != null &&
            identical(layout.sheet, _sheet) &&
            layout.scale == scale
        ? layout
        : _layout = SheetLayout(_sheet, scale: scale);
  }

  void _changed() => markUnsaved(_typed || (_edits?.isNotEmpty ?? false));

  void _lineChanged() {
    if (_lineProblem != null) {
      setState(() => _lineProblem = null);
    }
    _changed();
  }

  /// Puts what the selected cell holds into the line.
  void _fillLine() {
    _lineProblem = null;
    _untouched = _text.write(_edits!.contentAt(_selected.value).value, _format);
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
    final place = _selected.value;
    edits.change(place, edits.contentAt(place).copyWith(value: value));
    setState(_fillLine);
    _changed();
    return true;
  }

  void _giveUp() {
    setState(_fillLine);
    _changed();
  }

  bool _select(Place place) {
    if (place == _selected.value) {
      return true;
    }
    if (!_enter()) {
      return false;
    }
    _selected.value = place;
    setState(_fillLine);
    return true;
  }

  bool _move({int down = 0, int right = 0}) =>
      _select(_layout!.step(_selected.value, down: down, right: right));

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
        edits.saved(sent, saved.sheet);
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

  void _toggle({bool bold = false, bool italic = false}) {
    if (!_enter()) {
      return;
    }
    final edits = _edits!;
    final now = edits.contentAt(_selected.value);
    edits.change(
      _selected.value,
      now.copyWith(
        bold: bold ? !now.bold : null,
        italic: italic ? !now.italic : null,
      ),
    );
  }

  /// Why the selected cell can't be changed, as a text's key.
  String? get _locked => _sheet.protected
      ? 'reports.sheet_protected'
      : switch (_sheet.lockAt(_selected.value)) {
          CellLock.array => 'reports.sheet_locked_array',
          CellLock.table => 'reports.sheet_locked_table',
          CellLock.pivot => 'reports.sheet_locked_pivot',
          null => null,
        };

  KeyEventResult _gridKey(KeyEvent event, {required bool canEdit}) {
    if (event is KeyUpEvent) {
      return KeyEventResult.ignored;
    }
    final keys = HardwareKeyboard.instance;
    final (key, shift) = (event.logicalKey, keys.isShiftPressed);
    final edits = _edits!;
    if (keys.isControlPressed || keys.isMetaPressed) {
      final action = switch (key) {
        LogicalKeyboardKey.keyZ when shift => () => _step(edits.redo),
        LogicalKeyboardKey.keyZ => () => _step(edits.undo),
        LogicalKeyboardKey.keyY => () => _step(edits.redo),
        LogicalKeyboardKey.keyB when canEdit => () => _toggle(bold: true),
        LogicalKeyboardKey.keyI when canEdit => () => _toggle(italic: true),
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
    switch (key) {
      case LogicalKeyboardKey.arrowDown:
        _move(down: 1);
      case LogicalKeyboardKey.arrowUp:
        _move(down: -1);
      case LogicalKeyboardKey.arrowRight:
        _move(right: 1);
      case LogicalKeyboardKey.arrowLeft:
        _move(right: -1);
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        _move(down: back);
      case LogicalKeyboardKey.tab:
        _move(right: back);
      case LogicalKeyboardKey.f2 when canEdit:
        _fromGrid = true;
        _lineFocus.requestFocus();
      case LogicalKeyboardKey.delete || LogicalKeyboardKey.backspace
          when canEdit:
        edits.change(
          _selected.value,
          edits.contentAt(_selected.value).copyWith(value: const EmptyCell()),
        );
        setState(_fillLine);
      default:
        final typed = event.character;
        if (!canEdit ||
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
    final canType = canEdit && locked == null && !_turning;
    return SafeArea(
      top: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (canEdit) _toolbar(context, edits, canType: canType),
          _contentLine(context, edits, locked, canType: canType),
          if (_turning) const LinearProgressIndicator(),
          Expanded(
            child: Focus(
              focusNode: _gridFocus,
              autofocus: true,
              onKeyEvent: (_, event) => _gridKey(event, canEdit: canType),
              child: SheetGrid(
                layout: layout,
                edits: edits,
                text: _text,
                selected: _selected,
                onSelect: (place) {
                  if (_select(place)) {
                    _gridFocus.requestFocus();
                  }
                },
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
    required bool canType,
  }) => ListenableBuilder(
    listenable: Listenable.merge([edits, _selected]),
    builder: (context, _) {
      final now = edits.contentAt(_selected.value);
      Widget button(
        IconData icon,
        String key,
        VoidCallback? onPressed, {
        bool? isOn,
      }) => IconButton(
        icon: Icon(icon),
        tooltip: context.t(key),
        isSelected: isOn,
        onPressed: onPressed,
      );
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: Spacing.small),
        child: Row(
          children: [
            button(
              Icons.undo,
              'reports.word_undo',
              edits.canUndo && !_turning ? () => _step(edits.undo) : null,
            ),
            button(
              Icons.redo,
              'reports.word_redo',
              edits.canRedo && !_turning ? () => _step(edits.redo) : null,
            ),
            button(
              Icons.format_bold,
              'reports.word_bold',
              canType ? () => _toggle(bold: true) : null,
              isOn: now.bold,
            ),
            button(
              Icons.format_italic,
              'reports.word_italic',
              canType ? () => _toggle(italic: true) : null,
              isOn: now.italic,
            ),
          ],
        ),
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
        final place = _selected.value;
        final waits =
            edits.contentAt(place).value is FormulaCell &&
            (edits.changesValues || _sheet.cellAt(place).outdated);
        final help = locked ?? (waits ? 'reports.sheet_outdated' : null);
        final problem = _lineProblem;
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
