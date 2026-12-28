import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/json_file.dart';
import 'package:bookserver/data/report_sync.dart';
import 'package:bookserver/data/report_text.dart';
import 'package:bookserver/data/reports_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/data/word_document.dart';
import 'package:bookserver/data/presentation.dart';
import 'package:bookserver/data/workbook.dart';
import 'package:path_provider/path_provider.dart';

/// The account reports are kept for, on its server.
typedef _Owner = ({String server, int userId});

/// The reports of the libraries the signed-in user sees. Each one opened is kept on the device, for its account, so that
/// it opens and is edited without the server; what is written then goes out once it answers. The
/// copies go as the session does, but for one with edits the server lacks: only the user's own
/// sign-out, which warns of it, deletes that.
class ReportsController {
  ReportsController({
    required this._session,
    required this._account,
    this._root = getApplicationSupportDirectory,
  });

  final SessionController _session;
  final AccountController _account;
  final Future<Directory> Function() _root;

  late final _accountsFile = JsonFile('accounts.json', folder: _folder);

  /// The account last named by each server, for a start without it.
  final _accounts = <String, int>{};
  final _kept = <_Kept>[];

  /// The reports on screen, and those whose last edits are on their way.
  final _active = <int, ReportSync>{};
  _Owner? _owner;
  Future<void>? _sending;

  /// Done once every copy asked to go is gone.
  Future<void> _deletions = Future.value();

  Future<Directory> _folder() async =>
      Directory('${(await _root()).path}/reports');

  Future<Directory> _copies() async =>
      Directory('${(await _folder()).path}/copies');

  /// Reads what the device keeps, and follows the session and the account from now on.
  Future<void> load() async {
    await _accountsFile.read((json) {
      if (json is! Map<String, Object?>) {
        throw const FormatException('Not a list of accounts.');
      }
      for (final MapEntry(:key, :value) in json.entries) {
        if (value is int) {
          _accounts[key] = value;
        }
      }
    });
    try {
      // Listed whole first: a broken copy is deleted as it is read.
      for (final file in await (await _copies()).list().toList()) {
        if (file is! File) {
          continue;
        }
        final name = file.uri.pathSegments.last;
        if (!name.endsWith('.json')) {
          // The rest of a write the app was killed in: a report's text no sign-out would find.
          await file.delete();
          continue;
        }
        final onDisk = JsonFile(name, folder: _copies);
        final kept = await onDisk.read((json) => _Kept.fromJson(json, onDisk));
        if (kept != null) {
          _kept.add(kept);
        }
      }
    } on FileSystemException {
      // Nothing kept yet.
    }
    _session.addListener(_follow);
    _account.addListener(_follow);
    _follow();
  }

  void dispose() {
    _session.removeListener(_follow);
    _account.removeListener(_follow);
  }

  void _follow() {
    switch (_session.stage) {
      case LoggedIn(:final server):
        final address = server.toString();
        final named = _account.account?.id;
        if (named != null && _accounts[address] != named) {
          _accounts[address] = named;
          _writeAccounts();
        }
        final id = named ?? _accounts[address];
        final owner = id == null ? null : (server: address, userId: id);
        if (owner != _owner) {
          _owner = owner;
          _active.clear();
          unawaited(sendWaiting());
        }
      case LoggedOut(:final server):
        final address = server.toString();
        if (_accounts.remove(address) != null) {
          _writeAccounts();
        }
        _owner = null;
        _active.clear();
        unawaited(
          _forget((kept) => kept.owner.server == address && !kept.waiting),
        );
      case NeedsServer() || UpdateNeeded():
        _owner = null;
        _active.clear();
    }
  }

  /// The reports kept on the device, of every library, the last changed first.
  List<ReportSummary> get kept =>
      _newestFirst(_kept.where((kept) => kept.owner == _owner));

  static List<ReportSummary> _newestFirst(Iterable<_Kept> reports) =>
      [for (final kept in reports) kept.summary]
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  /// The user sees only the libraries [libraryIds]: the copies of any other's reports go, but for
  /// those with edits the server lacks.
  Future<void> keepOnly(Set<int> libraryIds) => _forget(
    (kept) =>
        kept.owner == _owner &&
        !libraryIds.contains(kept.summary.libraryId) &&
        !kept.waiting &&
        !_active.containsKey(kept.summary.id),
  );

  /// The reports of the library [libraryId], the last changed first; while the server can't be
  /// reached, those kept on the device, if there are any.
  Future<List<ReportSummary>> reports(int libraryId) async {
    unawaited(sendWaiting());
    final owner = _owner;
    final before = {
      for (final kept in _kept)
        if (kept.owner == owner && kept.summary.libraryId == libraryId) kept,
    };
    final List<ReportSummary> reports;
    try {
      reports = await _session.authorized(
        (api, token) => ReportsApi(api).reports(token, libraryId),
      );
    } on ConnectionException {
      if (before.isEmpty) {
        rethrow;
      }
      return _newestFirst(before);
    }
    final there = {for (final report in reports) report.id: report.state};
    await _forget(
      (kept) => before.contains(kept) && !there.containsKey(kept.summary.id),
    );
    if (owner != null) {
      await _restate(owner, there);
    }
    return reports;
  }

  /// Makes the copies on the device say what the server says of their reports, by [states], so
  /// that they lie in the right folders without it. Reports on screen hear it themselves, and
  /// one with edits to send says it once they are out.
  Future<void> _restate(_Owner owner, Map<int, ReportState> states) async {
    for (final kept in [..._kept]) {
      final id = kept.summary.id;
      final state = states[id];
      if (kept.owner != owner ||
          state == null ||
          state == kept.summary.state ||
          kept.waiting ||
          _active.containsKey(id)) {
        continue;
      }
      final fromDevice = await _fromDevice(owner, id);
      if (owner != _owner) {
        return;
      }
      if (fromDevice == null) {
        continue;
      }
      // Opened meanwhile, the report on screen is the one to write its copy.
      final report = _active.putIfAbsent(id, () => fromDevice)..restate(state);
      await report.send();
      if (!report.shown && identical(_active[id], report)) {
        _active.remove(id);
      }
    }
  }

  /// A new, empty report of [kind] titled [title] in the [folder] of the library [libraryId]; it takes the
  /// server. Only a Markdown one is kept on the device.
  Future<ReportSummary> create(
    int libraryId,
    String title, {
    String folder = '',
    ReportKind kind = ReportKind.markdown,
  }) async {
    final owner = await _namedOwner();
    final content = await _callFor(owner)(
      (api, token) =>
          api.create(token, libraryId, title, folder: folder, kind: kind),
    );
    if (kind == ReportKind.markdown) {
      await _keep(owner, content.summary.id, ReportCopy.of(content));
    }
    return content.summary;
  }

  Future<ReportSummary> rename(int id, String title) async {
    final owner = await _namedOwner();
    final summary = await _callFor(owner)(
      (api, token) => api.rename(token, id, title),
    );
    final kept = await _fromDevice(owner, id);
    (_active[id] ?? kept)?.restate(summary.state);
    return summary;
  }

  /// Deletes the report [id] on the server and here; one that is gone there already counts.
  Future<void> delete(int id) async {
    final owner = await _namedOwner();
    try {
      await _callFor(owner)((api, token) => api.delete(token, id));
    } on ApiException catch (error) {
      if (error.status != 404) {
        rethrow;
      }
    }
    await _forget((kept) => kept.owner == owner && kept.summary.id == id);
  }

  /// The report [id] to read and write until [close], from the device if it is kept there, else
  /// from the server.
  Future<ReportSync> open(int id) async {
    final owner = await _namedOwner();
    final report =
        _active[id] ??
        await _fromDevice(owner, id) ??
        await _fromServer(owner, id);
    if (owner != _owner) {
      throw const SessionEndedException();
    }
    // What waits in it may have been taken up to be sent meanwhile.
    return _active.putIfAbsent(id, () => report)..show();
  }

  /// The [report] left the screen: its last edits still go out.
  Future<void> close(ReportSync report) async {
    final id = report.summary.id;
    await report.hide();
    if (!report.shown && identical(_active[id], report)) {
      _active.remove(id);
    }
  }

  /// The Word document [id], from the server.
  Future<WordDocument> document(int id) =>
      _session.authorized((api, token) => ReportsApi(api).document(token, id));

  /// Saves [blocks] into the Word document [id], opened at the revision [basedOn].
  Future<WordDocument> saveDocument(
    int id, {
    required int basedOn,
    required List<WordBlock> blocks,
  }) => _session.authorized(
    (api, token) =>
        ReportsApi(api)
            .saveDocument(token, id, basedOn: basedOn, blocks: blocks),
  );

  /// The Excel file [id] from the server, with one [sheet], its numbers written as in [language].
  Future<Workbook> workbook(int id, {int? sheet, required String language}) =>
      _session.authorized(
        (api, token) =>
            ReportsApi(api)
                .workbook(token, id, sheet: sheet, language: language),
      );

  /// Saves [changes] into the Excel file [id], opened at the revision [basedOn].
  Future<Workbook> saveWorkbook(
    int id, {
    required int basedOn,
    required WorkbookChanges changes,
    required int sheet,
    required String language,
  }) => _session.authorized(
    (api, token) => ReportsApi(api).saveWorkbook(
      token,
      id,
      basedOn: basedOn,
      changes: changes,
      sheet: sheet,
      language: language,
    ),
  );

  /// What the formulas of [sheet] in the Excel file [id], opened at the revision [basedOn], would
  /// come to with [changes]; nothing is saved.
  Future<Map<Place, CellResult>> workbookResults(
    int id, {
    required int basedOn,
    required WorkbookChanges changes,
    required int sheet,
    required String language,
  }) => _session.authorized(
    (api, token) => ReportsApi(api).workbookResults(
      token,
      id,
      basedOn: basedOn,
      changes: changes,
      sheet: sheet,
      language: language,
    ),
  );

  /// Makes [change] to the sheets of the Excel file [id], opened at the revision [basedOn] with
  /// [sheet] shown; answers it with the sheet to show now.
  Future<Workbook> changeSheets(
    int id, {
    required int basedOn,
    required SheetChange change,
    required int sheet,
    required String language,
  }) => _session.authorized(
    (api, token) => ReportsApi(api).changeSheets(
      token,
      id,
      basedOn: basedOn,
      change: change,
      sheet: sheet,
      language: language,
    ),
  );

  /// The PowerPoint file [id], from the server.
  Future<Presentation> presentation(int id) => _session.authorized(
    (api, token) => ReportsApi(api).presentation(token, id),
  );

  /// Saves [changes] into the PowerPoint file [id], opened at the revision [basedOn].
  Future<Presentation> savePresentation(
    int id, {
    required int basedOn,
    required List<TextChange> changes,
  }) => _session.authorized(
    (api, token) =>
        ReportsApi(api)
            .savePresentation(token, id, basedOn: basedOn, changes: changes),
  );

  /// The file of the report [id] as the server has it, without what is unsaved or not sent yet.
  Future<Uint8List> file(int id) =>
      _session.authorized((api, token) => ReportsApi(api).file(token, id));

  /// What the pictures of a presentation are loaded with.
  SessionController get session => _session;

  /// The report's versions, the newest first.
  Future<List<ReportVersion>> versions(int id) =>
      _session.authorized((api, token) => ReportsApi(api).versions(token, id));

  /// The report's lines as they were at [revision].
  Future<List<ReportLine>> version(int id, int revision) => _session.authorized(
    (api, token) => ReportsApi(api).version(token, id, revision),
  );

  /// Sends the edits still waiting on the device, until the server can't be reached.
  Future<void> sendWaiting() =>
      _sending ??= _sendAll().whenComplete(() => _sending = null);

  Future<void> _sendAll() async {
    // Again for an account signed in meanwhile.
    for (var owner = _owner; owner != null;) {
      await _sendAllOf(owner);
      if (owner == _owner) {
        return;
      }
      owner = _owner;
    }
  }

  Future<void> _sendAllOf(_Owner owner) async {
    for (final report in [..._active.values]) {
      // With what was typed since it was last kept.
      await report.send();
      if (owner != _owner || report.problem == ReportProblem.offline) {
        return;
      }
    }
    for (final kept in [..._kept]) {
      if (kept.owner != owner || !kept.waiting) {
        continue;
      }
      final id = kept.summary.id;
      final fromDevice = await _fromDevice(owner, id);
      if (owner != _owner) {
        return;
      }
      if (fromDevice == null) {
        continue;
      }
      final report = _active.putIfAbsent(id, () => fromDevice);
      await report.send();
      if (!report.shown && identical(_active[id], report)) {
        _active.remove(id);
      }
      if (owner != _owner || report.problem == ReportProblem.offline) {
        return;
      }
    }
  }

  /// Whether the device keeps any of the user's reports.
  bool get keepsAny => _kept.any((kept) => kept.owner == _owner);

  /// How many of the user's reports have edits the server lacks, which signing out deletes.
  int get waitingCount => _kept
      .where(
        (kept) =>
            kept.owner == _owner &&
            (kept.waiting || (_active[kept.summary.id]?.waiting ?? false)),
      )
      .length;

  /// How many reports of any account on [server] have edits it lacks.
  int waitingOn(Uri server) => _kept
      .where((kept) => kept.owner.server == server.toString() && kept.waiting)
      .length;

  /// Sends what waits, runs [signOut], then deletes the account's reports from the device.
  Future<void> signOutWith(Future<void> Function() signOut) async {
    final owner = _owner;
    await sendWaiting();
    final active = [..._active.values];
    await signOut();
    // Before the copies: a report still on its way off the screen would keep itself again.
    for (final report in active) {
      await report.forget();
    }
    if (owner != null) {
      await _forget((kept) => kept.owner == owner);
    }
    // Those the ended session had deleted already.
    await _deletions;
  }

  /// Deletes every report of [server] from the device, of every account.
  Future<void> deleteServer(Uri server) =>
      _forget((kept) => kept.owner.server == server.toString());

  /// The account signed in, asked for again when the server hasn't named it.
  Future<_Owner> _namedOwner() async {
    if (_owner == null && _session.stage is LoggedIn) {
      final answered = Completer<void>();
      void hear() {
        if (!answered.isCompleted) {
          answered.complete();
        }
      }

      _account.addListener(hear);
      _session.addListener(hear);
      if (_account.status == AccountStatus.failed) {
        _account.reload();
      }
      await answered.future;
      _account.removeListener(hear);
      _session.removeListener(hear);
    }
    if (_session.stage is! LoggedIn) {
      throw const SessionEndedException();
    }
    return _owner ??
        (throw _account.failure ??
            const ConnectionException('The account is unknown.'));
  }

  /// Calls for [owner] alone: a report's id means another report to another account, whose session
  /// may be the one signed in by the time a call goes out.
  ReportsCall _callFor(_Owner owner) =>
      <T>(call) => _session.authorized((api, token) {
        if (owner != _owner) {
          throw const SessionEndedException();
        }
        return call(ReportsApi(api), token);
      });

  ReportSync _syncOf(_Owner owner, ReportCopy copy) => ReportSync(
    call: _callFor(owner),
    keep: (kept) => _keep(owner, copy.summary.id, kept),
    copy: copy,
  );

  Future<ReportSync?> _fromDevice(_Owner owner, int id) async {
    final kept = _find(owner, id);
    final copy = await kept?.file.read((json) => _Kept.parse(json).$2);
    return copy == null ? null : _syncOf(owner, copy);
  }

  Future<ReportSync> _fromServer(_Owner owner, int id) async {
    final copy = ReportCopy.of(
      await _callFor(owner)((api, token) => api.report(token, id)),
    );
    await _keep(owner, id, copy);
    return _syncOf(owner, copy);
  }

  _Kept? _find(_Owner owner, int id) {
    for (final kept in _kept) {
      if (kept.owner == owner && kept.summary.id == id) {
        return kept;
      }
    }
    return null;
  }

  Future<void> _keep(_Owner owner, int id, ReportCopy? copy) async {
    final kept = _find(owner, id);
    // An answer may come after the account left, whose copies are gone.
    if (copy == null || (owner != _owner && !copy.waiting)) {
      _kept.remove(kept);
      await _deleteQuietly(kept);
      return;
    }
    final file =
        kept?.file ?? JsonFile('${newReportId()}.json', folder: _copies);
    if (kept == null) {
      _kept.add(
        _Kept(
          owner: owner,
          summary: copy.summary,
          waiting: copy.waiting,
          file: file,
        ),
      );
    } else {
      kept
        ..summary = copy.summary
        ..waiting = copy.waiting;
    }
    try {
      await file.write({
        'server': owner.server,
        'user_id': owner.userId,
        'report': copy.toJson(),
      });
    } on FileSystemException {
      // The next write holds everything again.
    }
  }

  Future<void> _forget(bool Function(_Kept kept) which) async {
    for (final kept in [..._kept.where(which)]) {
      _kept.remove(kept);
      if (kept.owner == _owner) {
        await _active.remove(kept.summary.id)?.forget(deleted: true);
      }
      await _deleteQuietly(kept);
    }
  }

  Future<void> _deleteQuietly(_Kept? kept) {
    final done = Future.sync(() async {
      try {
        await kept?.file.delete();
      } on FileSystemException {
        // Left behind, it is read at the next start, and goes as its report does.
      }
    });
    _deletions = Future.wait([_deletions, done]);
    return done;
  }

  void _writeAccounts() => unawaited(
    _accountsFile
        .write(_accounts)
        .catchError(
          (Object _) {},
          test: (error) => error is FileSystemException,
        ),
  );
}

/// A report on the device, without its text.
class _Kept {
  _Kept({
    required this.owner,
    required this.summary,
    required this.waiting,
    required this.file,
  });

  factory _Kept.fromJson(Object? json, JsonFile file) {
    final (owner, copy) = parse(json);
    return _Kept(
      owner: owner,
      summary: copy.summary,
      waiting: copy.waiting,
      file: file,
    );
  }

  final _Owner owner;
  ReportSummary summary;

  /// Whether the server may lack something of it.
  bool waiting;
  final JsonFile file;

  static (_Owner, ReportCopy) parse(Object? json) => switch (json) {
    {
      'server': final String server,
      'user_id': final int userId,
      'report': final Object report,
    } =>
      ((server: server, userId: userId), ReportCopy.fromJson(report)),
    _ => throw const FormatException('Not a kept report.'),
  };
}
