import 'package:bookserver/data/workbook.dart';
import 'package:flutter/foundation.dart';

/// What of a cell can be changed.
@immutable
class CellContent {
  const CellContent(this.value, {this.bold = false, this.italic = false});

  final CellValue value;
  final bool bold;
  final bool italic;

  CellContent copyWith({CellValue? value, bool? bold, bool? italic}) =>
      CellContent(
        value ?? this.value,
        bold: bold ?? this.bold,
        italic: italic ?? this.italic,
      );

  @override
  bool operator ==(Object other) =>
      other is CellContent &&
      other.value == value &&
      other.bold == bold &&
      other.italic == italic;

  @override
  int get hashCode => Object.hash(value, bold, italic);
}

typedef _Key = ({int sheet, Place place});
typedef _Step = ({_Key cell, CellContent before, CellContent after});

/// The changes to a workbook that aren't in its file yet, over all its sheets, with undo and redo.
class WorkbookEdits extends ChangeNotifier {
  WorkbookEdits(this._sheet);

  Sheet _sheet;

  /// Only the cells that differ from the file, each with what the file has in [_inFile].
  final _now = <_Key, CellContent>{};
  final _inFile = <_Key, CellContent>{};
  final _undo = <_Step>[];
  final _redo = <_Step>[];

  /// How many of [_undo] are in the changes being saved; null while none are.
  int? _sent;

  /// The sheet on the screen, as the file has it.
  Sheet get sheet => _sheet;
  set sheet(Sheet sheet) {
    _sheet = sheet;
    notifyListeners();
  }

  bool get isEmpty => _now.isEmpty;
  bool get isNotEmpty => _now.isNotEmpty;

  // During a save there is no telling yet what the file holds.
  bool get canUndo => _undo.isNotEmpty && _sent == null;
  bool get canRedo => _redo.isNotEmpty && _sent == null;

  /// Whether a value differs from the file's, so that any formula's result may no longer hold.
  bool get changesValues => _changesValues;
  var _changesValues = false;

  /// What the cell at [place] of the shown sheet holds, changes included.
  CellContent contentAt(Place place) =>
      _now[(sheet: _sheet.number, place: place)] ?? _read(place);

  /// Whether the value at [place] of the shown sheet isn't the file's.
  bool changedAt(Place place) {
    final content = _now[(sheet: _sheet.number, place: place)];
    return content != null && content.value != _read(place).value;
  }

  CellContent _read(Place place) {
    final cell = _sheet.cellAt(place);
    return CellContent(
      cell.value,
      bold: cell.look.bold,
      italic: cell.look.italic,
    );
  }

  /// Gives the cell at [place] of the shown sheet [content].
  void change(Place place, CellContent content) {
    final before = contentAt(place);
    if (content == before) {
      return;
    }
    final cell = (sheet: _sheet.number, place: place);
    _inFile.putIfAbsent(cell, () => _read(place));
    _undo.add((cell: cell, before: before, after: content));
    _redo.clear();
    _put(cell, content);
    _tell();
  }

  /// Takes the last change back, and answers where it was.
  ({int sheet, Place place})? undo() {
    if (!canUndo) {
      return null;
    }
    final step = _undo.removeLast();
    _redo.add(step);
    _put(step.cell, step.before);
    _tell();
    return step.cell;
  }

  /// Makes the last change taken back again, and answers where it is.
  ({int sheet, Place place})? redo() {
    if (!canRedo) {
      return null;
    }
    final step = _redo.removeLast();
    _undo.add(step);
    _put(step.cell, step.after);
    _tell();
    return step.cell;
  }

  /// The changes to save; [saved] or [notSaved] says what came of them.
  List<CellChange> send() {
    _sent = _undo.length;
    notifyListeners();
    return [
      for (final MapEntry(key: cell, value: now) in _now.entries)
        if (_inFile[cell]! case final file)
          CellChange(
            cell.sheet,
            cell.place,
            value: now.value == file.value ? null : now.value,
            bold: now.bold == file.bold ? null : now.bold,
            italic: now.italic == file.italic ? null : now.italic,
          ),
    ];
  }

  /// The changes [send] answered are in the file, whose shown sheet is now [sheet]. What was made
  /// since stays unsaved. What is saved can't be undone: a typed date has changed the cell's
  /// format, which its old value wouldn't bring back.
  void saved(List<CellChange> sent, Sheet sheet) {
    final now = Map.of(_now);
    _sheet = sheet;
    for (final change in sent) {
      final cell = (sheet: change.sheet, place: change.place);
      final before = _inFile[cell]!;
      final content = before.copyWith(
        value: change.value,
        bold: change.bold,
        italic: change.italic,
      );
      final after = now[cell] ?? before;
      _inFile[cell] = cell.sheet == sheet.number ? _read(cell.place) : content;
      if (after == content) {
        _now.remove(cell);
      } else {
        _put(cell, after);
      }
    }
    _undo.removeRange(0, _sent!);
    _redo.clear();
    _sent = null;
    _tell();
  }

  void notSaved() {
    _sent = null;
    notifyListeners();
  }

  void _put(_Key cell, CellContent content) {
    if (content == _inFile[cell]) {
      _now.remove(cell);
    } else {
      _now[cell] = content;
    }
  }

  void _tell() {
    _changesValues = _now.entries.any(
      (entry) => entry.value.value != _inFile[entry.key]!.value,
    );
    notifyListeners();
  }
}
