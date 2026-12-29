import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/browse_api.dart';

/// What asked for a scan.
enum ScanTrigger {
  /// An admin: Scan all, or a folder's Scan now.
  request,

  /// A folder was added.
  directoryAdded,

  /// Files changed in an added folder.
  watcher,
}

/// What a running scan does: look for the books, then read them.
enum ScanPhase { walking, reading }

/// How a scan ended.
enum ScanOutcome {
  /// It ran to its end; what it couldn't read is among its problems.
  completed,

  /// It stopped early, and its counts are as far as it got.
  failed,
}

/// The scan the server runs now.
class RunningScan {
  const RunningScan({
    required this.folders,
    required this.triggers,
    required this.startedAt,
    required this.phase,
    required this.found,
    required this.added,
    required this.updated,
    required this.unchanged,
    required this.moved,
    required this.failed,
    required this.book,
    required this.elapsed,
  });

  /// The folders it reads, as full paths on the server; null for every added folder.
  final List<String>? folders;

  final List<ScanTrigger> triggers;
  final DateTime startedAt;
  final ScanPhase phase;

  /// The books it found so far.
  final int found;

  final int added;
  final int updated;
  final int unchanged;
  final int moved;

  /// The books it couldn't read or store so far.
  final int failed;

  /// The book it reads now, as its path inside its added folder; null while it looks for books.
  final String? book;

  /// How long it has run, by the server's clock.
  final Duration elapsed;

  /// The books it found that it is done with.
  int get handled => added + updated + unchanged + moved + failed;
}

/// A scan asked for that hasn't started: every request since the running one started, merged.
class PendingScan {
  const PendingScan({required this.folders, required this.triggers});

  /// As [RunningScan.folders].
  final List<String>? folders;

  final List<ScanTrigger> triggers;
}

/// The last scan that ended.
class FinishedScan {
  const FinishedScan({
    required this.folders,
    required this.triggers,
    required this.startedAt,
    required this.finishedAt,
    required this.outcome,
    required this.added,
    required this.updated,
    required this.unchanged,
    required this.moved,
    required this.removed,
    required this.problemCount,
    required this.problems,
    required this.measures,
  });

  /// As [RunningScan.folders].
  final List<String>? folders;

  final List<ScanTrigger> triggers;
  final DateTime startedAt;
  final DateTime finishedAt;
  final ScanOutcome outcome;
  final int added;
  final int updated;
  final int unchanged;
  final int moved;
  final int removed;

  /// Every problem it had; [problems] lists the first 100.
  final int problemCount;

  final List<ScanProblem> problems;

  /// Where its time went; null for a scan that stopped early.
  final ScanMeasures? measures;
}

/// Where a scan's time went: each step summed over the whole scan.
class ScanMeasures {
  const ScanMeasures({
    required this.walk,
    required this.hash,
    required this.details,
    required this.store,
    required this.threads,
    required this.bytesHashed,
    required this.slowest,
  });

  /// Looking for the books in the folders.
  final Duration walk;

  /// Reading new and changed files whole, to tell them apart.
  final Duration hash;

  /// Reading details and covers out of the files, and writing the covers.
  final Duration details;

  /// Looking the books up in the catalog and writing it.
  final Duration store;

  /// How many threads read at once; the steps' times are summed over them.
  final int threads;

  final int bytesHashed;

  /// The books that took longest, slowest first.
  final List<SlowBook> slowest;
}

/// A book among a scan's slowest.
class SlowBook {
  const SlowBook({
    required this.directoryId,
    required this.path,
    required this.format,
    required this.size,
    required this.took,
  });

  /// The added folder it lies in.
  final int directoryId;

  /// Its path inside that folder.
  final String path;

  final BookFormat format;

  /// In bytes; null when the server couldn't tell.
  final int? size;

  /// Every step of it.
  final Duration took;
}

/// A folder or a book a scan couldn't read or store.
class ScanProblem {
  const ScanProblem({
    required this.directoryId,
    required this.path,
    required this.key,
  });

  /// The added folder it lies in.
  final int directoryId;

  /// Its path inside that folder; empty for the folder itself.
  final String path;

  /// What went wrong, such as `file_unreadable`: its text is `scan_problems.<key>`.
  final String key;
}

/// Whether a scan runs and how far it got, the scan that waits, and how the last one ended.
class ScanStatus {
  const ScanStatus({
    required this.current,
    required this.pending,
    required this.last,
  });

  final RunningScan? current;
  final PendingScan? pending;
  final FinishedScan? last;

  /// Whether a scan runs or waits: the server refuses another meanwhile.
  bool get busy => current != null || pending != null;
}

/// The server's scans of its added folders, for an admin: their status, and starting one.
class ScanApi {
  ScanApi(this._client);

  final ApiClient _client;

  Future<ScanStatus> status(String sessionToken) async => _status(
    await _client.getJson('/api/v1/scan/status', bearer: sessionToken),
  );

  /// Starts a scan of every added folder in the background, and answers the status that shows it
  /// waiting. Refused with `scan_in_progress` while a scan runs or waits.
  Future<ScanStatus> scanAll(String sessionToken) async =>
      _status(await _client.postJson('/api/v1/scan', bearer: sessionToken));

  /// Starts a scan of the added folder [directoryId] in the background, and answers as [scanAll]
  /// does. Refused as [scanAll] is, and with `not_found` for a folder that isn't added.
  Future<ScanStatus> scanFolder(String sessionToken, int directoryId) async =>
      _status(
        await _client.postJson(
          '/api/v1/directories/$directoryId/scan',
          bearer: sessionToken,
        ),
      );

  static ScanStatus _status(Object? json) => switch (json) {
    {
      'current': final Object? current,
      'pending': final Object? pending,
      'last': final Object? last,
    } =>
      ScanStatus(
        current: current == null ? null : _running(current),
        pending: pending == null ? null : _pending(pending),
        last: last == null ? null : _finished(last),
      ),
    _ => throw const FormatException('Not a scan status.'),
  };

  static RunningScan _running(Object json) => switch (json) {
    {
      'scope': final Object? scope,
      'triggers': final List<Object?> triggers,
      'started_at': final int startedAt,
      'phase': final String phase,
      'found': final int found,
      'added': final int added,
      'updated': final int updated,
      'unchanged': final int unchanged,
      'moved': final int moved,
      'failed': final int failed,
      'book': final String? book,
      'elapsed_seconds': final int elapsedSeconds,
    } =>
      RunningScan(
        folders: _folders(scope),
        triggers: _triggers(triggers),
        startedAt: _fromUnixSeconds(startedAt),
        phase: switch (phase) {
          'walking' => ScanPhase.walking,
          'reading' => ScanPhase.reading,
          _ => throw FormatException('Not a scan phase: $phase'),
        },
        found: found,
        added: added,
        updated: updated,
        unchanged: unchanged,
        moved: moved,
        failed: failed,
        book: book,
        elapsed: Duration(seconds: elapsedSeconds),
      ),
    _ => throw const FormatException('Not a running scan.'),
  };

  static PendingScan _pending(Object json) => switch (json) {
    {'scope': final Object? scope, 'triggers': final List<Object?> triggers} =>
      PendingScan(folders: _folders(scope), triggers: _triggers(triggers)),
    _ => throw const FormatException('Not a waiting scan.'),
  };

  static FinishedScan _finished(Object json) => switch (json) {
    {
      'scope': final Object? scope,
      'triggers': final List<Object?> triggers,
      'started_at': final int startedAt,
      'finished_at': final int finishedAt,
      'outcome': final String outcome,
      'added': final int added,
      'updated': final int updated,
      'unchanged': final int unchanged,
      'moved': final int moved,
      'removed': final int removed,
      'failure_count': final int problemCount,
      'failures': final List<Object?> problems,
      'measures': final Object? measures,
    } =>
      FinishedScan(
        folders: _folders(scope),
        triggers: _triggers(triggers),
        startedAt: _fromUnixSeconds(startedAt),
        finishedAt: _fromUnixSeconds(finishedAt),
        outcome: switch (outcome) {
          'completed' => ScanOutcome.completed,
          'failed' => ScanOutcome.failed,
          _ => throw FormatException('Not a scan outcome: $outcome'),
        },
        added: added,
        updated: updated,
        unchanged: unchanged,
        moved: moved,
        removed: removed,
        problemCount: problemCount,
        problems: [for (final problem in problems) _problem(problem)],
        measures: measures == null ? null : _measures(measures),
      ),
    _ => throw const FormatException('Not a finished scan.'),
  };

  static ScanMeasures _measures(Object json) => switch (json) {
    {
      'walk_ms': final int walk,
      'hash_ms': final int hash,
      'details_ms': final int details,
      'store_ms': final int store,
      'threads': final int threads,
      'bytes_hashed': final int bytesHashed,
      'slowest': final List<Object?> slowest,
    } =>
      ScanMeasures(
        walk: Duration(milliseconds: walk),
        hash: Duration(milliseconds: hash),
        details: Duration(milliseconds: details),
        store: Duration(milliseconds: store),
        threads: threads,
        bytesHashed: bytesHashed,
        slowest: [for (final book in slowest) _slowBook(book)],
      ),
    _ => throw const FormatException('Not the measures of a scan.'),
  };

  static SlowBook _slowBook(Object? json) => switch (json) {
    {
      'directory_id': final int directoryId,
      'relative_path': final String path,
      'format': final String format,
      'size': final int? size,
      'ms': final int took,
    } =>
      SlowBook(
        directoryId: directoryId,
        path: path,
        format: BookFormat.fromServer(format),
        size: size,
        took: Duration(milliseconds: took),
      ),
    _ => throw const FormatException('Not a slow book.'),
  };

  static ScanProblem _problem(Object? json) => switch (json) {
    {
      'directory_id': final int directoryId,
      'relative_path': final String path,
      'error_key': final String key,
    } =>
      ScanProblem(directoryId: directoryId, path: path, key: key),
    _ => throw const FormatException('Not a scan problem.'),
  };

  static List<String>? _folders(Object? scope) => switch (scope) {
    'all' => null,
    {'folders': final List<Object?> folders} => [
      for (final folder in folders)
        if (folder is String)
          folder
        else
          throw const FormatException('Not a folder.'),
    ],
    _ => throw const FormatException('Not a scan scope.'),
  };

  // A trigger a newer server adds is left out: it only explains the scan, which still shows.
  static List<ScanTrigger> _triggers(List<Object?> json) => [
    for (final trigger in json)
      ?switch (trigger) {
        'request' => ScanTrigger.request,
        'directory_added' => ScanTrigger.directoryAdded,
        'watcher' => ScanTrigger.watcher,
        _ => null,
      },
  ];
}

DateTime _fromUnixSeconds(int seconds) =>
    DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
