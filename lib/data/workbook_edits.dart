import 'dart:math';

import 'package:bookserver/data/workbook.dart';
import 'package:flutter/foundation.dart';

/// What of a cell can be changed.
@immutable
class CellContent {
  const CellContent(this.value, [this.look = const CellLook()]);

  final CellValue value;
  final CellLook look;

  CellContent copyWith({CellValue? value, CellLook? look}) =>
      CellContent(value ?? this.value, look ?? this.look);

  @override
  bool operator ==(Object other) =>
      other is CellContent && other.value == value && other.look == look;

  @override
  int get hashCode => Object.hash(value, look);
}

/// A row or a column.
typedef LineKey = ({SheetLines line, int number});

/// The merged areas of a sheet, in any order.
@immutable
class _Merged {
  const _Merged(this.areas);

  final List<Area> areas;

  @override
  bool operator ==(Object other) =>
      other is _Merged && setEquals(other.areas.toSet(), areas.toSet());

  @override
  int get hashCode => Object.hashAllUnordered(areas);
}

/// Stands for a sheet's merged areas beside its cells and lines.
const _mergedKey = 'merged';

/// What is changed: a [Place], whose value is a [CellContent]; a [LineKey], whose value is its size;
/// or [_mergedKey], whose value is a [_Merged].
typedef _Key = ({int sheet, Object what});
typedef _Step = ({
  int sheet,
  Place place,
  Map<_Key, Object?> before,
  Map<_Key, Object?> after,
});

/// The changes to a workbook that aren't in its file yet, over all its sheets, with undo and redo.
class WorkbookEdits extends ChangeNotifier {
  WorkbookEdits(this._sheet);

  /// The most a save takes.
  static const most = 10000;

  Sheet _sheet;

  /// Only what differs from the file, each with what the file has in [_inFile].
  final _now = <_Key, Object?>{};
  final _inFile = <_Key, Object?>{};

  /// The default size of each sheet's text a change was made to.
  final _defaultSizes = <int, double>{};
  final _undo = <_Step>[];
  final _redo = <_Step>[];

  /// The changes being saved, and how many of [_undo] are in them; null while none are.
  ({Map<_Key, Object?> changes, int steps})? _sent;

  /// The sheet on the screen, as the file has it.
  Sheet get sheet => _sheet;
  set sheet(Sheet sheet) {
    _sheet = sheet;
    _shape++;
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

  /// Another number once rows or columns may stand elsewhere.
  int get shape => _shape;
  var _shape = 0;

  _Key _key(Object what) => (sheet: _sheet.number, what: what);

  Object? _at(Object what) {
    final key = _key(what);
    return _now.containsKey(key) ? _now[key] : _read(what);
  }

  Object? _read(Object what) => switch (what) {
    final Place place => _contentInFile(place),
    (line: SheetLines.rows, :final int number) =>
      _sheet.rows.where((row) => row.row == number).firstOrNull?.height,
    (line: SheetLines.columns, :final int number) =>
      _sheet.columns
          .where((entry) => entry.first <= number && number <= entry.last)
          .firstOrNull
          ?.width,
    _ => _Merged(_sheet.merged),
  };

  CellContent _contentInFile(Place place) {
    final cell = _sheet.cellAt(place);
    return CellContent(cell.value, cell.look);
  }

  /// What the cell at [place] of the shown sheet holds, changes included.
  CellContent contentAt(Place place) => _at(place)! as CellContent;

  /// Whether the value at [place] of the shown sheet isn't the file's.
  bool changedAt(Place place) =>
      contentAt(place).value != _sheet.cellAt(place).value;

  /// The cells of the shown sheet with something in them or changed.
  Iterable<Place> get places => {..._sheet.cells.keys, ..._changed<Place>()};

  Iterable<T> _changed<T extends Object>() sync* {
    for (final key in _now.keys) {
      if (key.sheet == _sheet.number) {
        if (key.what case final T what) {
          yield what;
        }
      }
    }
  }

  /// The sizes of the shown sheet's rows and columns that aren't the file's.
  Map<LineKey, double?> get sizes => {
    for (final line in _changed<LineKey>()) line: _at(line) as double?,
  };

  /// The shown sheet's merged areas.
  List<Area> get merged => (_at(_mergedKey)! as _Merged).areas;

  Area? mergedAt(Place place) {
    for (final area in merged) {
      if (area.contains(place)) {
        return area;
      }
    }
    return null;
  }

  /// The last row and column with something in them.
  Place get lastUsed {
    var (row, column) = (1, 1);
    for (final place in places) {
      row = max(row, place.row);
      column = max(column, place.column);
    }
    return (row: row, column: column);
  }

  /// Gives the cell at [place] of the shown sheet [content].
  void change(Place place, CellContent content) =>
      changeAll(place, cells: {place: content});

  /// Makes all these changes to the shown sheet as one step, which undo comes back to at [place].
  /// False, and none is made, when a save couldn't take that many.
  bool changeAll(
    Place place, {
    Map<Place, CellContent> cells = const {},
    Map<LineKey, double?> sizes = const {},
    List<Area>? merged,
  }) {
    final wanted = <Object, Object?>{
      ...cells,
      ...sizes,
      if (merged != null) _mergedKey: _Merged(merged),
    };
    final before = <_Key, Object?>{};
    final after = <_Key, Object?>{};
    for (final MapEntry(key: what, :value) in wanted.entries) {
      final old = _at(what);
      if (old != value) {
        before[_key(what)] = old;
        after[_key(what)] = value;
      }
    }
    if (after.isEmpty) {
      return true;
    }
    final fresh = after.keys.where((key) => !_now.containsKey(key));
    if (_now.length + fresh.length > most) {
      return false;
    }
    for (final key in after.keys) {
      if (!_inFile.containsKey(key)) {
        _inFile[key] = _read(key.what);
      }
    }
    _defaultSizes[_sheet.number] = _sheet.defaultSize;
    _undo.add((
      sheet: _sheet.number,
      place: place,
      before: before,
      after: after,
    ));
    _redo.clear();
    after.forEach(_put);
    _tell();
    return true;
  }

  /// Takes the last step back, and answers where it was.
  ({int sheet, Place place})? undo() {
    if (!canUndo) {
      return null;
    }
    final step = _undo.removeLast();
    _redo.add(step);
    step.before.forEach(_put);
    _tell();
    return (sheet: step.sheet, place: step.place);
  }

  /// Makes the last step taken back again, and answers where it is.
  ({int sheet, Place place})? redo() {
    if (!canRedo) {
      return null;
    }
    final step = _redo.removeLast();
    _undo.add(step);
    step.after.forEach(_put);
    _tell();
    return (sheet: step.sheet, place: step.place);
  }

  /// The changes to save; [saved] or [notSaved] says what came of them.
  WorkbookChanges send() {
    _sent = (changes: Map.of(_now), steps: _undo.length);
    final cells = <CellChange>[];
    final sizes = <SizeChange>[];
    final merges = <MergeChange>[];
    for (final MapEntry(:key, value: now) in _now.entries) {
      final file = _inFile[key];
      switch (key.what) {
        case final Place place:
          final (content, old) = (now! as CellContent, file! as CellContent);
          cells.add(
            CellChange(
              key.sheet,
              place,
              value: content.value == old.value ? null : content.value,
              look: content.look.changesFrom(
                old.look,
                _defaultSizes[key.sheet]!,
              ),
            ),
          );
        case (:final SheetLines line, :final int number):
          sizes.add((
            sheet: key.sheet,
            line: line,
            first: number,
            last: number,
            size: now as double?,
          ));
        case _:
          final (areas, old) = (
            (now! as _Merged).areas.toSet(),
            (file! as _Merged).areas.toSet(),
          );
          merges.add((
            sheet: key.sheet,
            merge: areas.difference(old).toList(),
            split: old.difference(areas).toList(),
          ));
      }
    }
    notifyListeners();
    return WorkbookChanges(cells: cells, sizes: _joined(sizes), merges: merges);
  }

  /// Neighbours of the same size in one.
  static List<SizeChange> _joined(List<SizeChange> sizes) {
    sizes.sort((one, other) {
      final sheet = one.sheet - other.sheet;
      final line = one.line.index - other.line.index;
      return sheet != 0
          ? sheet
          : line != 0
          ? line
          : one.first - other.first;
    });
    final joined = <SizeChange>[];
    for (final next in sizes) {
      final last = joined.lastOrNull;
      if (last != null &&
          last.sheet == next.sheet &&
          last.line == next.line &&
          last.size == next.size &&
          last.last + 1 == next.first) {
        joined.last = (
          sheet: last.sheet,
          line: last.line,
          first: last.first,
          last: next.last,
          size: last.size,
        );
      } else {
        joined.add(next);
      }
    }
    return joined;
  }

  /// The changes [send] answered are in the file, whose shown sheet is now [sheet]. What was made
  /// since stays unsaved. What is saved can't be undone: a typed date has changed the cell's
  /// format, which its old value wouldn't bring back.
  void saved(Sheet sheet) {
    final now = Map.of(_now);
    final (:changes, :steps) = _sent!;
    _sheet = sheet;
    for (final MapEntry(:key, value: sent) in changes.entries) {
      final after = now.containsKey(key) ? now[key] : _inFile[key];
      _inFile[key] = key.sheet == sheet.number ? _read(key.what) : sent;
      if (after == sent) {
        _now.remove(key);
      } else {
        _put(key, after);
      }
    }
    _undo.removeRange(0, steps);
    _redo.clear();
    _sent = null;
    _shape++;
    _tell();
  }

  void notSaved() {
    _sent = null;
    notifyListeners();
  }

  void _put(_Key key, Object? value) {
    if (value == _inFile[key]) {
      _now.remove(key);
    } else {
      _now[key] = value;
    }
    // A wrapped or larger text makes its row higher, so any cell counts.
    _shape++;
  }

  void _tell() {
    _changesValues = _now.entries.any(
      (entry) =>
          entry.value is CellContent &&
          (entry.value! as CellContent).value !=
              (_inFile[entry.key]! as CellContent).value,
    );
    notifyListeners();
  }
}
