import 'dart:math';

import 'package:bookserver/data/sheet_rules.dart';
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

/// A formula's result as a cell shows it.
typedef ShownResult = ({
  String shown,
  bool numeric,

  /// There is none to show.
  bool waits,

  /// The server hasn't said yet what the changes made of it.
  bool isOld,
});

/// Stands for a sheet's merged areas beside its cells and lines.
const _mergedKey = 'merged';

/// The rules of a sheet, in their order.
@immutable
class _Rules {
  const _Rules(this.list);

  final List<SheetRule> list;

  @override
  bool operator ==(Object other) =>
      other is _Rules && listEquals(other.list, list);

  @override
  int get hashCode => Object.hashAll(list);
}

const _rulesKey = 'rules';

/// What is changed: a [Place], whose value is a [CellContent]; a [LineKey], whose value is its size;
/// [_mergedKey], whose value is a [_Merged]; or [_rulesKey], whose value is a [_Rules].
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

  /// The results the changes lead to on the shown sheet, each with what its cell held then, and
  /// the [state] they were asked for in.
  var _results = const <Place, (CellContent, CellResult)>{};
  int? _resultsFor;

  /// Another number once a formula may come to something else, or show it in another format.
  int get state => _state;
  var _state = 0;

  /// The sheet on the screen, as the file has it.
  Sheet get sheet => _sheet;
  set sheet(Sheet sheet) {
    _sheet = sheet;
    _dropResults();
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

  /// Whether only the server can tell what the formulas of the shown sheet come to now.
  bool get needsResults =>
      _changesResults &&
      places.any((place) => contentAt(place).value is FormulaCell);
  var _changesResults = false;

  static bool _isSameToFormulas(Object? one, Object? other) =>
      one is! CellContent ||
      other is! CellContent ||
      one.value == other.value &&
          one.look.format == other.look.format &&
          one.look.numberLook == other.look.numberLook;

  /// Takes in the [results] asked for when [state] was [askedAt]; those of an older state are
  /// thrown away.
  void takeResults(int askedAt, Map<Place, CellResult> results) {
    if (askedAt != _state) {
      return;
    }
    _results = {
      for (final MapEntry(key: place, value: result) in results.entries)
        place: (contentAt(place), result),
    };
    _resultsFor = askedAt;
    _shape++;
    notifyListeners();
  }

  void _dropResults() {
    _results = const {};
    _resultsFor = null;
    _state++;
  }

  /// What the formula at [place] of the shown sheet comes to, as far as is known. Until new
  /// results come, the last ones stay, but for a cell that holds something else by now.
  ShownResult resultAt(Place place) {
    final now = contentAt(place);
    final isOld = _changesValues && _resultsFor != _state;
    if (_results[place] case (final then, final result)
        when _isSameToFormulas(then, now)) {
      return (
        shown: result.shown,
        numeric: result.numeric,
        waits: result.outdated,
        isOld: isOld,
      );
    }
    final cell = _sheet.cellAt(place);
    final isChanged = changedAt(place);
    return (
      shown: isChanged ? '' : cell.shown,
      numeric: !isChanged && cell.numeric,
      waits: isChanged || cell.outdated,
      isOld:
          isOld || !_isSameToFormulas(CellContent(cell.value, cell.look), now),
    );
  }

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
    _rulesKey => _Rules(_sheet.rules),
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

  /// The shown sheet's conditional formatting, the rule that counts most first.
  List<SheetRule> get rules => (_at(_rulesKey)! as _Rules).list;

  /// Whether only a save can tell which cells [rule] is true of.
  bool waits(SheetRule rule) {
    final old = _sheet.rules.where((old) => old.id == rule.id).firstOrNull;
    final (content, before) = (rule.content, old?.content);
    return content != null && (before == null || !before.asksAs(content));
  }

  /// The rules cells can show, worked out anew once something changed.
  List<SheetRule> get _known {
    if (_knownFor != _shape) {
      _knownFor = _shape;
      _knownRules = [
        for (final rule in rules)
          if (rule.content != null && rule.hidden == null && !waits(rule)) rule,
      ];
    }
    return _knownRules;
  }

  var _knownRules = const <SheetRule>[];
  int? _knownFor;

  /// How the cell at [place] of the shown sheet looks with the rules that were true of it in the
  /// file, and whether its fill is one of theirs.
  ({CellLook look, bool isFilled}) ruledAt(Place place) {
    final own = contentAt(place).look;
    final cell = _sheet.cellAt(place);
    final isEmpty = cell.value is EmptyCell;
    if (_known.isEmpty ||
        !isEmpty && cell.rules.isEmpty && cell.scales.isEmpty) {
      return (look: own, isFilled: false);
    }
    bool? bold, italic, underline, strikethrough;
    int? color, fill;
    CellBorders borders = noBorders;
    for (final rule in _known) {
      final content = rule.content!;
      final isTrue = isEmpty
          ? rule.fitsEmpty && content.areas.any((area) => area.contains(place))
          : cell.rules.contains(rule.id) || cell.scales.containsKey(rule.id);
      if (!isTrue) {
        continue;
      }
      // The first to say something has the say, for each part of a look by itself.
      final look = content.look;
      bold ??= look.bold;
      italic ??= look.italic;
      underline ??= look.underline;
      strikethrough ??= look.strikethrough;
      color ??= look.color;
      fill ??= cell.scales[rule.id] ?? look.fill;
      borders = (
        left: borders.left ?? look.borders.left,
        right: borders.right ?? look.borders.right,
        top: borders.top ?? look.borders.top,
        bottom: borders.bottom ?? look.borders.bottom,
      );
      if (content.stop) {
        break;
      }
    }
    return (
      look: own.copyWith(
        bold: bold,
        italic: italic,
        underline: underline,
        strikethrough: strikethrough,
        color: color == null ? null : () => color,
        fill: fill == null ? null : () => fill,
        borders: (
          left: borders.left ?? own.borders.left,
          right: borders.right ?? own.borders.right,
          top: borders.top ?? own.borders.top,
          bottom: borders.bottom ?? own.borders.bottom,
        ),
      ),
      isFilled: fill != null,
    );
  }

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
    List<SheetRule>? rules,
  }) {
    final wanted = <Object, Object?>{
      ...cells,
      ...sizes,
      if (merged != null) _mergedKey: _Merged(merged),
      if (rules != null) _rulesKey: _Rules(rules),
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
    notifyListeners();
    return changes;
  }

  /// All that isn't in the file yet, as the server takes it.
  WorkbookChanges get changes {
    final cells = <CellChange>[];
    final sizes = <SizeChange>[];
    final merges = <MergeChange>[];
    final rules = <RulesChange>[];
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
        case _rulesKey:
          final old = {
            for (final rule in (file! as _Rules).list) rule.id: rule.content,
          };
          rules.add((
            sheet: key.sheet,
            rules: [
              for (final SheetRule(:id, :content) in (now! as _Rules).list)
                (
                  id: id,
                  changed: id == null || old[id] != content ? content : null,
                ),
            ],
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
    return WorkbookChanges(
      cells: cells,
      sizes: _joined(sizes),
      merges: merges,
      rules: rules,
    );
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
    _undo.removeRange(0, steps);
    _redo.clear();
    _sheet = sheet;
    for (final MapEntry(:key, value: sent) in changes.entries) {
      var after = now.containsKey(key) ? now[key] : _inFile[key];
      if (key.what == _rulesKey) {
        if (key.sheet != sheet.number) {
          // It has new ids there, which come once it is shown.
          _now.remove(key);
          _inFile.remove(key);
          continue;
        }
        final isSame = after == sent;
        _Rules renumbered(Object? rules) =>
            _renumbered(rules! as _Rules, sent! as _Rules, sheet.rules);
        after = renumbered(after);
        for (final (at, step) in _undo.indexed) {
          if (step.after.containsKey(key)) {
            _undo[at] = (
              sheet: step.sheet,
              place: step.place,
              before: {...step.before, key: renumbered(step.before[key])},
              after: {...step.after, key: renumbered(step.after[key])},
            );
          }
        }
        _inFile[key] = _read(key.what);
        if (isSame) {
          _now.remove(key);
        } else {
          _put(key, after);
        }
        continue;
      }
      _inFile[key] = key.sheet == sheet.number ? _read(key.what) : sent;
      if (after == sent) {
        _now.remove(key);
      } else {
        _put(key, after);
      }
    }
    _sent = null;
    _shape++;
    _dropResults();
    _tell();
  }

  /// [rules] with the ids of the [saved] ones, which stand in the order they were [sent] in.
  static _Rules _renumbered(_Rules rules, _Rules sent, List<SheetRule> saved) {
    final left = {for (var at = 0; at < saved.length; at++) at};
    return _Rules([
      for (final rule in rules.list)
        () {
          int? at(bool Function(SheetRule) isIt) =>
              left.where((at) => isIt(sent.list[at])).firstOrNull;
          if (at((sent) => sent == rule) case final same?
              when left.remove(same)) {
            return saved[same];
          }
          final content = rule.content;
          if (content == null) {
            return rule;
          }
          final own = rule.id == null ? null : at((it) => it.id == rule.id);
          left.remove(own);
          return SheetRule(
            id: own == null ? null : saved[own].id,
            content: content,
          );
        }(),
    ]);
  }

  void notSaved() {
    _sent = null;
    notifyListeners();
  }

  void _put(_Key key, Object? value) {
    if (!_isSameToFormulas(_now[key] ?? _inFile[key], value)) {
      _state++;
    }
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
    _changesResults = _now.entries.any(
      (entry) => !_isSameToFormulas(entry.value, _inFile[entry.key]),
    );
    if (!_changesResults) {
      _results = const {};
    }
    notifyListeners();
  }
}
