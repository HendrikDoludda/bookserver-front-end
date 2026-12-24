import 'dart:async';
import 'dart:convert';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/report_text.dart';
import 'package:bookserver/data/reports_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:flutter/foundation.dart';

/// Why a report's edits aren't on the server, or its others not here.
enum ReportProblem {
  /// The server can't be reached; tried again.
  offline,

  /// The server has no room for more in this report; tried again at the next edit.
  full,

  /// A line is longer than the server takes; tried again at the next edit.
  lineTooLong,

  /// The server refused the edits; tried again at the next one.
  refused,

  /// The server doesn't know the report: it was deleted, or reports are switched off.
  missing,

  /// Another device deleted the report.
  deleted,
}

/// A report as the device keeps it: the [lines] the server had at [revision], and what the user
/// made of them since.
class ReportCopy {
  const ReportCopy({
    required this.summary,
    required this.revision,
    required this.lines,
    this.text,
    this.sent,
  });

  ReportCopy.of(ReportContent content)
    : this(
        summary: content.summary,
        revision: content.revision,
        lines: content.lines,
      );

  final ReportSummary summary;
  final int revision;
  final List<ReportLine> lines;

  /// The user's text; null while it is what [lines] make.
  final String? text;

  /// Edits made on [lines] whose answer hasn't come: the server may have them already.
  final List<SentEdit>? sent;

  /// Whether the server may lack something of it.
  bool get waiting => text != null || sent != null;

  Map<String, Object?> toJson() => {
    'id': summary.id,
    'title': summary.title,
    'updated_at': summary.updatedAt.millisecondsSinceEpoch ~/ 1000,
    'revision': revision,
    'lines': [for (final line in lines) line.toJson()],
    'text': text,
    'sent': switch (sent) {
      final sent? => [for (final edit in sent) edit.toJson()],
      null => null,
    },
  };

  static ReportCopy fromJson(Object? json) => switch (json) {
    {
      'revision': final int revision,
      'lines': final Object lines,
      'text': final String? text,
      'sent': final List<Object?>? sent,
    } =>
      ReportCopy(
        summary: ReportSummary.fromJson(json),
        revision: revision,
        lines: ReportLine.listFromJson(lines),
        text: text,
        sent: sent == null
            ? null
            : [for (final edit in sent) SentEdit.fromJson(edit)],
      ),
    _ => throw const FormatException('Not a kept report.'),
  };
}

/// Calls the server for the account a report belongs to; throws a [SessionEndedException] once
/// another, or none, is signed in.
typedef ReportsCall = Future<T> Function<T>(
  Future<T> Function(ReportsApi api, String token) call,
);

/// One report kept in step with the server. What the user [write]s goes out [saveAfter] the last
/// change, one batch at a time, each kept on the device before it is sent, so that one whose
/// answer was lost is sent again as the same edits. While the report is [show]n, what other
/// devices change comes in as they do it.
class ReportSync extends ChangeNotifier {
  ReportSync({
    required this._call,
    required this._keep,
    required ReportCopy copy,
  }) : _summary = copy.summary,
       _base = copy.lines,
       _revision = copy.revision,
       _text = copy.text ?? textOf(copy.lines),
       _dirty = copy.text != null,
       _sent = copy.sent;

  static const saveAfter = Duration(seconds: 2);
  static const _shortestPause = Duration(seconds: 1);
  static const _longestPause = Duration(seconds: 30);

  /// Half of what the server takes in a request, in bytes.
  static const _largestBatch = 1000000;

  final ReportsCall _call;

  /// Keeps the copy on the device, or forgets it when it is null; never throws.
  final Future<void> Function(ReportCopy? copy) _keep;

  ReportSummary _summary;

  /// The server's lines at [_revision]: they stay while [_sent] waits for its answer.
  List<ReportLine> _base;
  int _revision;
  String _text;

  /// Whether [_text] differs from the server's.
  bool _dirty;

  /// Whether the difference is to be sent now.
  var _due = false;
  List<SentEdit>? _sent;

  /// What the event stream told, not taken yet.
  final _news = <ReportChanges>[];

  /// The log no longer leads from [_base] to the report as it is: it is read whole.
  var _readsWhole = false;

  /// How often in a row the server refused edits made on what it had just answered.
  var _refusals = 0;
  ReportProblem? _problem;

  var _shown = false;
  var _forgotten = false;
  Completer<void>? _held;
  Timer? _saving;
  Timer? _retry;
  var _retryAfter = _shortestPause;
  Future<void>? _syncing;
  Future<void> _turn = Future.value();

  /// The last change's way onto the device.
  Future<void> _stored = Future.value();
  StreamSubscription<ReportEvent>? _events;
  Completer<void>? _streamEnded;
  Timer? _pause;

  /// Counts the [_listen]s started: any but the last one stops.
  var _listens = 0;
  Completer<void>? _paused;

  /// Told how the text was carried over whenever another device's change goes into it.
  void Function(CarriedText carried)? onCarried;

  ReportSummary get summary => _summary;

  String get text => _text;

  ReportProblem? get problem => _problem;

  /// Whether it follows the server, as while it is on screen.
  bool get shown => _shown;

  /// Whether the server may lack something of the text.
  bool get waiting => _dirty || _sent != null;

  /// Whether the report is over: what is written goes nowhere.
  bool get deleted => _problem == ReportProblem.deleted;

  /// Follows the report on the server, and sends what waits, until [hide].
  void show() {
    if (_shown) {
      return;
    }
    _shown = true;
    if (_problem == ReportProblem.missing) {
      _problem = null;
    }
    unawaited(_listen());
    unawaited(send());
  }

  /// Stops following the report; done once what waits was sent, or couldn't be.
  Future<void> hide() async {
    _shown = false;
    onCarried = null;
    held = false;
    _saving?.cancel();
    _retry?.cancel();
    _pause?.cancel();
    _complete(_paused);
    unawaited(_events?.cancel());
    _complete(_streamEnded);
    await send();
  }

  /// Whether other devices' changes stay out of the text for now, as while an input method is
  /// composing in it.
  set held(bool held) {
    if (held && _shown) {
      _held ??= Completer();
    } else {
      final waited = _held;
      _held = null;
      _complete(waited);
    }
  }

  /// The user made the text [text].
  void write(String text) {
    final written = withPlainBreaks(text);
    if (written == _text || deleted) {
      return;
    }
    _text = written;
    _dirty = true;
    _summary = ReportSummary(
      id: _summary.id,
      title: _summary.title,
      updatedAt: DateTime.now(),
    );
    _refusals = 0;
    if (_problem
        case ReportProblem.full ||
            ReportProblem.lineTooLong ||
            ReportProblem.refused) {
      _problem = null;
    }
    _saving?.cancel();
    _saving = Timer(saveAfter, () => unawaited(send()));
    notifyListeners();
  }

  /// Keeps the text on the device and sends what waits now; done once it was sent, or couldn't
  /// be, and the device has it so.
  Future<void> send() async {
    _saving?.cancel();
    if (_dirty) {
      _due = true;
      await _store();
    }
    await _sync();
    await _stored;
  }

  /// The report's new title, as the server took it.
  void retitled(ReportSummary summary) {
    _summary = summary;
    _changed();
  }

  /// The report is gone from the server, or the account from the device.
  Future<void> forget({bool deleted = false}) async {
    _forgotten = true;
    if (deleted) {
      _problem = ReportProblem.deleted;
      notifyListeners();
    }
    await _keep(null);
  }

  /// Makes the report say again what it said at [revision]. What waits is sent first, so that the
  /// history has it; a [ConnectionException] when it couldn't be.
  Future<void> restore(int revision) async {
    await send();
    if (waiting) {
      throw const ConnectionException('Edits still wait.');
    }
    await _inTurn(() async {
      final content = await _call(
        (api, token) => api.restore(token, _summary.id, revision),
      );
      await _takeWhole(content, _base);
    });
    await _store();
    notifyListeners();
  }

  Future<T> _inTurn<T>(Future<T> Function() step) {
    final done = _turn.then((_) => step());
    _turn = done.then((_) {}, onError: (_) {});
    return done;
  }

  Future<void> _sync() => _syncing ??= _inTurn(_syncAll);

  Future<void> _syncAll() async {
    try {
      while (!_forgotten) {
        if (_sent case final sent?) {
          await _sendBatch(sent);
        } else if (_readsWhole) {
          await _takeWhole(await _whole(), _base);
        } else if (_news.isNotEmpty) {
          await _takeNews(_news.removeAt(0));
        } else if (_dirty && _due) {
          if (!await _makeBatch()) {
            return;
          }
        } else {
          return;
        }
        _retryAfter = _shortestPause;
        if (_problem == ReportProblem.offline) {
          _problem = null;
        }
        _changed();
      }
    } on SessionEndedException {
      // It goes on once the account is signed in again.
    } on ApiException catch (error) {
      if (error.status == 404) {
        _show(ReportProblem.missing);
      } else {
        _tryAgain();
      }
    } on Exception {
      _tryAgain();
    } finally {
      // Before anything else runs, so that what comes next starts a new round.
      _syncing = null;
    }
  }

  void _tryAgain() {
    _show(ReportProblem.offline);
    if (!_shown) {
      return;
    }
    _retry?.cancel();
    _retry = Timer(_retryAfter, () => unawaited(_sync()));
    _retryAfter = _longer(_retryAfter);
  }

  /// Turns the difference between the text and the server's lines into the next edits to send;
  /// whether they can be.
  Future<bool> _makeBatch() async {
    _due = false;
    final lines = linesOf(_text, _base);
    if (lines.any((line) => _tooLong(line.text))) {
      _show(ReportProblem.lineTooLong);
      return false;
    }
    final edits = editsBetween(_base, lines);
    if (edits.isEmpty) {
      _dirty = false;
      return true;
    }
    final batch = <SentEdit>[];
    var bytes = 0;
    for (final edit in edits) {
      final sent = SentEdit(newReportId(), edit);
      bytes += utf8.encode(jsonEncode(sent.toJson())).length;
      if (batch.isNotEmpty &&
          (bytes > _largestBatch || batch.length == ReportsApi.mostEdits)) {
        _due = true;
        break;
      }
      batch.add(sent);
    }
    _sent = batch;
    await _store();
    return true;
  }

  // The server counts characters, of which some take two units here.
  static bool _tooLong(String line) =>
      line.length > ReportsApi.longestLine &&
      line.runes.length > ReportsApi.longestLine;

  Future<void> _sendBatch(List<SentEdit> sent) async {
    final after = withEdits(_base, [for (final edit in sent) edit.edit]);
    final ReportChanges changes;
    try {
      changes = await _call(
        (api, token) =>
            api.send(token, _summary.id, basedOn: _revision, edits: sent),
      );
    } on ApiException catch (error) {
      switch (error.status) {
        case 400:
          await _startOver(sent, after);
        case 409:
          _sent = null;
          _dirty = true;
          _due = false;
          _show(ReportProblem.full);
        default:
          rethrow;
      }
      return;
    }
    final lines = _following(changes);
    if (lines != null) {
      final from = _renamed(after, sent, changes, lines);
      await _move(from, lines, changes.revision);
    } else {
      await _takeWhole(await _whole(), after);
    }
    _refusals = 0;
    if (!deleted) {
      _problem = null;
    }
  }

  /// The edits [sent] name lines the server no longer knows: what the user wrote is made on the
  /// report as it is now instead. Refused again even so, they wait for the next edit.
  Future<void> _startOver(List<SentEdit> sent, List<ReportLine> after) async {
    if (_refusals > 0) {
      _sent = null;
      _dirty = true;
      _due = false;
      _show(ReportProblem.refused);
      return;
    }
    final content = await _whole();
    _refusals++;
    final there = {for (final line in content.lines) line.id};
    final taken = sent.any(
      (edit) => edit.edit is InsertLine && there.contains(edit.edit.line),
    );
    await _takeWhole(content, taken ? after : _base);
    _due = _dirty;
  }

  Future<ReportContent> _whole() =>
      _call((api, token) => api.report(token, _summary.id));

  Future<void> _takeWhole(ReportContent content, List<ReportLine> from) async {
    await _move(from, content.lines, content.revision);
    _readsWhole = false;
    _summary = content.summary;
  }

  Future<void> _takeNews(ReportChanges changes) async {
    if (changes.revision <= _revision) {
      return;
    }
    final lines = _following(changes);
    if (lines == null) {
      _readsWhole = true;
    } else {
      await _move(_base, lines, changes.revision);
    }
  }

  /// The server's lines after [changes]; null when they don't lead there from [_base].
  List<ReportLine>? _following(ReportChanges changes) {
    final fresh = [
      for (final edit in changes.edits)
        if (edit.revision > _revision) edit,
    ];
    if (fresh.isEmpty) {
      return changes.revision == _revision ? _base : null;
    }
    if (fresh.first.revision != _revision + 1 ||
        fresh.last.revision != changes.revision) {
      return null;
    }
    try {
      return withEdits(_base, [for (final edit in fresh) edit.edit]);
    } on EditDoesNotFit {
      return null;
    }
  }

  /// [after], the lines as this device's edits [sent] made them, under the ids the server gave: an
  /// edit of a line another device had changed became a line of its own.
  static List<ReportLine> _renamed(
    List<ReportLine> after,
    List<SentEdit> sent,
    ReportChanges changes,
    List<ReportLine> lines,
  ) {
    final there = {for (final line in lines) line.id: line.text};
    final own = {for (final edit in sent) edit.edit.line};
    final split = <String, String>{};
    for (final (:edit, revision: _) in changes.edits) {
      if (edit case InsertLine(:final line, :final after?, :final text)
          when !own.contains(line)) {
        for (final SentEdit(edit: one) in sent) {
          if (one is EditLine &&
              one.line == after &&
              one.text == text &&
              there[after] != text) {
            split[after] = line;
          }
        }
      }
    }
    return split.isEmpty
        ? after
        : [
            for (final line in after)
              ReportLine(split[line.id] ?? line.id, line.text),
          ];
  }

  /// The server's lines are [to] now, at [revision], with whatever was sent; the text was made of
  /// [from]. Waits while [held], if that changes the text.
  Future<void> _move(
    List<ReportLine> from,
    List<ReportLine> to,
    int revision,
  ) async {
    final baseText = textOf(to);
    CarriedText? carried;
    while (true) {
      carried = _text == baseText
          ? null
          : carriedOver(_text, from: from, to: to);
      final held = _held;
      if (held == null || carried == null || carried.text == _text) {
        break;
      }
      await held.future;
    }
    _sent = null;
    _base = to;
    _revision = revision;
    if (carried != null && carried.text != _text) {
      _text = carried.text;
      onCarried?.call(carried);
    }
    _dirty = _text != baseText;
  }

  /// Keeps the event stream open while the report is shown, opening it again when it ends or
  /// breaks, after pauses that grow while the server can't be reached.
  Future<void> _listen() async {
    final listen = ++_listens;
    bool wanted() => _shown && !_forgotten && listen == _listens;
    var pause = _shortestPause;
    while (wanted()) {
      try {
        final events = await _call(
          (api, token) => api.events(token, _summary.id, after: _revision),
        );
        if (!wanted()) {
          // Listened to only to cancel it, which closes its connection.
          await events.listen(null).cancel();
          return;
        }
        pause = _shortestPause;
        if (_problem == ReportProblem.offline) {
          _show(null);
        }
        unawaited(_sync());
        final ended = _streamEnded = Completer<void>();
        _events = events.listen(
          _hear,
          onError: (Object _) {
            unawaited(_events?.cancel());
            _complete(ended);
          },
          onDone: () => _complete(ended),
        );
        await ended.future;
        _events = null;
      } on SessionEndedException {
        return;
      } on ApiException catch (error) {
        switch (error.status) {
          case 404:
            _show(ReportProblem.missing);
            return;
          case 400:
            // A server restored from a backup is behind this device.
            _readsWhole = true;
            unawaited(_sync());
          default:
            _show(ReportProblem.offline);
        }
      } on Exception {
        _show(ReportProblem.offline);
      }
      if (!wanted()) {
        return;
      }
      final paused = _paused = Completer<void>();
      _pause = Timer(pause, () => _complete(paused));
      pause = _longer(pause);
      await paused.future;
    }
  }

  void _hear(ReportEvent event) {
    switch (event) {
      case ReportTitled(:final title):
        if (title != _summary.title) {
          retitled(
            ReportSummary(
              id: _summary.id,
              title: title,
              updatedAt: _summary.updatedAt,
            ),
          );
        }
      case ReportEdited(:final changes):
        _news.add(changes);
        unawaited(_sync());
      case ReportDeleted():
        unawaited(forget(deleted: true));
    }
  }

  void _changed() {
    _stored = _store();
    notifyListeners();
  }

  void _show(ReportProblem? problem) {
    if (deleted || problem == _problem) {
      return;
    }
    _problem = problem;
    notifyListeners();
  }

  Future<void> _store() async {
    if (_forgotten) {
      return;
    }
    await _keep(
      ReportCopy(
        summary: _summary,
        revision: _revision,
        lines: _base,
        text: _dirty ? _text : null,
        sent: _sent,
      ),
    );
  }

  static Duration _longer(Duration pause) =>
      pause * 2 < _longestPause ? pause * 2 : _longestPause;

  static void _complete(Completer<void>? completer) {
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
  }
}
