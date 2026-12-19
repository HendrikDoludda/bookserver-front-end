import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// The folder the downloads live under on [operatingSystem]: the app's support folder, as
/// `catalog.json`'s, but on Windows its local AppData folder.
Future<Directory> Function() downloadsRootFor(String operatingSystem) =>
    // Windows' support folder is the roaming one, which a domain copies to its server at every
    // sign-out.
    operatingSystem == 'windows'
    ? getApplicationCacheDirectory
    : getApplicationSupportDirectory;

/// A downloaded book's place, kept on the device as well: where its reader opens without the
/// server, and what waits for the server until it answers.
abstract interface class LocalProgress {
  /// The reader reached [place] in the book [bookId] at [at], marking it [finished] unless that is
  /// null. A downloaded book keeps it as its place, waiting for the server. Answers the mark to
  /// send with it: [finished], else the one a place still waiting for the book carries.
  bool? reached(
    int bookId,
    Place place, {
    bool? finished,
    required DateTime at,
  });

  /// The server took the place reached at [at] in the book [bookId], or refused it for good:
  /// nothing waits for it any more, unless a place reached later does.
  void settled(int bookId, DateTime at);
}

/// A book kept on the device: its own answer as the server sent it, and its files.
class StoredBook {
  const StoredBook._({
    required this.folder,
    required this.book,
    required this.details,
    required this.pages,
    required this.tracks,
    required this.hasCover,
  });

  final Directory folder;

  /// As a list of books shows it.
  final Book book;
  final BookDetails details;

  /// A CBZ's or an image folder's pages, in reading order; null for any other book.
  final List<BookPage>? pages;

  /// An audio book's tracks and the chapters its files mark; null for any other book.
  final BookTracks? tracks;

  final bool hasCover;

  int get id => book.id;

  /// Null for a book in no series.
  int? get seriesId => details.seriesId;

  /// A PDF's, an EPUB's or an audio book's in one file whole file.
  File get file => File('${folder.path}/file');

  /// Page [number] of a CBZ or an image folder, counted from 1 as [BookPage.number] counts.
  File pageFile(int number) => File('${folder.path}/pages/$number');

  /// Track [number] of an audio book, counted from 1 as [BookTrack.number] counts: a book in one
  /// file is its own track 1.
  File trackFile(int number) => details.format == BookFormat.audio
      ? file
      : File('${folder.path}/tracks/$number');

  /// Its cover as the server sent it; null when it sent none.
  File? get cover => hasCover ? File('${folder.path}/cover') : null;
}

/// A series with a downloaded book: its own answer as the server sent it, and its cover.
class StoredSeries {
  const StoredSeries._({
    required this.folder,
    required this.series,
    required this.hasCover,
  });

  final Directory folder;
  final Series series;
  final bool hasCover;

  /// Its cover as the server sent it; null when it sent none.
  File? get cover => hasCover ? File('${folder.path}/cover') : null;
}

/// Where a download that isn't stored yet stands.
enum DownloadPhase { waiting, running, failed }

/// A download asked for and not stored yet.
class DownloadJob {
  DownloadJob._(this.bookId, this._seriesId);

  final int bookId;

  /// Its series: the one it was asked for from, then its own once its details arrive. Null for a
  /// book in none, and until then for one asked for outside its series.
  int? get seriesId => _seriesId;
  int? _seriesId;

  var _phase = DownloadPhase.waiting;
  int? _percent;
  Exception? _failure;
  final _cancel = Completer<void>();

  /// Stopped by the user, who wants nothing of it kept; any other stop keeps what it fetched.
  var _dropped = false;

  DownloadPhase get phase => _phase;

  /// How much of it has arrived, in whole percents, while it runs; null while its size is unknown.
  int? get percent => _percent;

  /// Why it failed, once it has; null for one that failed before the app started.
  Exception? get failure => _failure;

  void _stop() {
    if (!_cancel.isCompleted) {
      _cancel.complete();
    }
  }

  /// Throws [DownloadCancelled] once the download is stopped.
  void _check() {
    if (_cancel.isCompleted) {
      throw const DownloadCancelled();
    }
  }
}

/// The signed-in account whose downloads the app shows, on its server, and their folder.
@immutable
class _Owner {
  const _Owner(this.server, this.userId, this.folder);

  final Uri server;
  final int userId;
  final Directory folder;

  @override
  bool operator ==(Object other) =>
      other is _Owner && other.server == server && other.userId == userId;

  @override
  int get hashCode => Object.hash(server, userId);
}

/// A downloaded book's place as the device knows it, and whether it still waits for the server.
@immutable
class _DevicePlace {
  const _DevicePlace({
    required this.progress,
    required this.at,
    this.waiting = false,
    this.mark,
  });

  /// [toJson]'s output; a [FormatException] for anything else.
  factory _DevicePlace.fromJson(Object? json) => switch (json) {
    {
      'position': final int? position,
      'total': final int? total,
      'finished': final bool finished,
      'at': final int at,
      'waiting': final bool waiting,
      'mark': final bool? mark,
    } =>
      _DevicePlace(
        progress: Progress(
          place: position == null || total == null
              ? null
              : (position: position, total: total),
          finished: finished,
        ),
        at: DateTime.fromMicrosecondsSinceEpoch(at),
        waiting: waiting && position != null && total != null,
        mark: mark,
      ),
    _ => throw const FormatException('Not a kept place.'),
  };

  final Progress progress;

  /// When the place was reached.
  final DateTime at;
  final bool waiting;

  /// The mark that waits with it: the reader marked the book finished, or unmarked it.
  final bool? mark;

  /// The same place, no longer waiting.
  _DevicePlace get sent => _DevicePlace(progress: progress, at: at);

  Object? toJson() => {
    'position': progress.place?.position,
    'total': progress.place?.total,
    'finished': progress.finished,
    'at': at.microsecondsSinceEpoch,
    'waiting': waiting,
    'mark': mark,
  };
}

/// The books downloaded for the signed-in account on this device, and the downloads on their way:
/// one book at a time, in the order asked, while the app runs. They follow the session and the
/// account — none show before the server names the account or, when it doesn't answer, before
/// the device's `account.json` for the server does — and so does each downloaded book's place.
class DownloadsController extends ChangeNotifier implements LocalProgress {
  DownloadsController({
    required this._session,
    required this._account,
    required this._root,
    this._clock = DateTime.now,
  });

  final SessionController _session;
  final AccountController _account;

  /// Null keeps downloads off, as for an app that keeps nothing on the device.
  final Future<Directory> Function()? _root;
  final DateTime Function() _clock;

  _Owner? _owner;
  var _ready = false;
  var _disposed = false;
  final _books = <int, StoredBook>{};
  final _series = <int, StoredSeries>{};
  final _places = <int, _DevicePlace>{};

  /// In the order asked, so the first waiting one is the next to run.
  final _jobs = <int, DownloadJob>{};
  DownloadJob? _running;
  Future<void>? _sending;

  // Writes, moves and deletions run one after another, each checking the owner it was meant for:
  // a write for an account just forgotten would make its folder again.
  Future<void> _disk = Future.value();

  /// Completes once the disk work asked for so far is done.
  @visibleForTesting
  Future<void> get diskWork => _disk;

  /// Whether the signed-in account's downloads are known: until then the app offers none.
  bool get ready => _ready;

  /// The account's downloaded books.
  Iterable<StoredBook> get books => _books.values;

  /// How many books the account has downloaded.
  int get count => _books.length;

  /// The downloaded book [bookId]; null for one not downloaded.
  StoredBook? stored(int bookId) => _books[bookId];

  /// The series [seriesId] of a downloaded book; null while none of its books is downloaded.
  StoredSeries? storedSeries(int seriesId) => _series[seriesId];

  /// The download of the book [bookId] that isn't stored yet; null for none.
  DownloadJob? jobOf(int bookId) => _jobs[bookId];

  /// The downloads not stored yet, in the order asked.
  Iterable<DownloadJob> get jobs => _jobs.values;

  /// The downloaded books of the series [seriesId].
  Iterable<StoredBook> booksOf(int seriesId) =>
      _books.values.where((book) => book.seriesId == seriesId);

  /// The user's progress in the downloaded book [bookId] as the device knows it.
  Progress progressOf(int bookId) =>
      _places[bookId]?.progress ??
      _books[bookId]?.details.progress ??
      Progress.none;

  /// Follows the session and the account from now on.
  void load() {
    _session.addListener(_follow);
    _account.addListener(_follow);
    _follow();
  }

  @override
  void dispose() {
    _disposed = true;
    _session.removeListener(_follow);
    _account.removeListener(_follow);
    for (final job in _jobs.values) {
      job._stop();
    }
    super.dispose();
  }

  void _follow() {
    final stage = _session.stage;
    if (stage is! LoggedIn) {
      _switchTo(null);
      if (stage case LoggedOut(:final server) when _root != null) {
        // A session that ends takes the device's word for the account with it.
        _unattended(
          () => _onDisk(() async => _deleteQuietly(await _accountFile(server))),
        );
      }
      return;
    }
    final server = stage.server;
    final account = _account.account;
    switch (_account.status) {
      case AccountStatus.admin || AccountStatus.member when account != null:
        _unattended(() => _openAnswered(server, account.id));
      case AccountStatus.failed when _owner?.server != server:
        _unattended(() => _openFromAccountFile(server));
      case AccountStatus.asking when _owner?.server != server:
        _switchTo(null);
      default:
    }
  }

  /// Shows the downloads of the account the server just named, and keeps its name for an offline
  /// start.
  Future<void> _openAnswered(Uri server, int userId) async {
    if (_root == null) {
      return;
    }
    final owner = _Owner(server, userId, await _ownerFolder(server, userId));
    if (owner == _owner ||
        !_signedInTo(server) ||
        _account.account?.id != userId) {
      return;
    }
    // Queued before the switch queues its read, so the account's name is on disk before its
    // downloads count as ready: an offline start then never opens the account before it.
    final written = _onDisk(() async {
      if (owner != _owner) {
        return;
      }
      final file = await _accountFile(server);
      await file.parent.create(recursive: true);
      await file.writeAsString(jsonEncode({'user_id': userId}), flush: true);
    });
    _switchTo(owner);
    await written;
  }

  /// Shows the downloads of the account the device last heard the server name, when the server
  /// doesn't answer.
  Future<void> _openFromAccountFile(Uri server) async {
    if (_root == null) {
      return;
    }
    final userId = await _onDisk(() async {
      try {
        final json = jsonDecode(
          await (await _accountFile(server)).readAsString(),
        );
        return json is Map<String, Object?> && json['user_id'] is int
            ? json['user_id'] as int
            : null;
      } on Exception {
        return null;
      }
    });
    if (userId == null ||
        _account.status != AccountStatus.failed ||
        !_signedInTo(server) ||
        _owner?.server == server) {
      return;
    }
    _switchTo(_Owner(server, userId, await _ownerFolder(server, userId)));
  }

  bool _signedInTo(Uri server) => switch (_session.stage) {
    LoggedIn(server: final signedIn) => signedIn == server,
    _ => false,
  };

  void _switchTo(_Owner? owner) {
    if (owner == _owner) {
      return;
    }
    for (final job in _jobs.values) {
      job._stop();
    }
    _jobs.clear();
    _books.clear();
    _series.clear();
    _places.clear();
    _owner = owner;
    _ready = false;
    _notify();
    if (owner != null) {
      _unattended(() => _open(owner));
    }
  }

  /// Reads [owner]'s downloads and the queue of those on their way, sweeping what a stop or a
  /// failed delete left behind.
  Future<void> _open(_Owner owner) async {
    final found = await _onDisk(() => _readFolder(owner));
    if (owner != _owner || found == null) {
      return;
    }
    final (books, series, places, queue) = found;
    _books.addAll(books);
    _series.addAll(series);
    _places.addAll(places);
    for (final (:id, :seriesId, :failed) in queue) {
      _jobs[id] = DownloadJob._(id, seriesId)
        .._phase = failed ? DownloadPhase.failed : DownloadPhase.waiting;
    }
    _ready = true;
    _notify();
    unawaited(_run());
  }

  Future<
    (
      Map<int, StoredBook>,
      Map<int, StoredSeries>,
      Map<int, _DevicePlace>,
      List<_Queued>,
    )?
  >
  _readFolder(_Owner owner) async {
    if (owner != _owner) {
      return null;
    }
    final books = await _readNewest(_booksFolder(owner), _readBook);
    final seriesWithBooks = {for (final book in books.values) book.seriesId};
    final series = await _readNewest(
      _seriesFolder(owner),
      _readSeries,
      keep: seriesWithBooks.contains,
    );
    final places = <int, _DevicePlace>{};
    try {
      final json = jsonDecode(await _progressFile(owner).readAsString());
      if (json is Map<String, Object?>) {
        for (final MapEntry(:key, :value) in json.entries) {
          final id = int.tryParse(key);
          if (id == null) {
            continue;
          }
          try {
            final place = _DevicePlace.fromJson(value);
            if (place.waiting || books.containsKey(id)) {
              places[id] = place;
            }
          } on FormatException {
            // A broken place loses only itself.
          }
        }
      }
    } on Exception {
      // No place kept yet, or a file that isn't JSON: the books open at their stored places.
    }
    final queue = <_Queued>[];
    try {
      final json = jsonDecode(await _queueFile(owner).readAsString());
      if (json is List<Object?>) {
        for (final entry in json) {
          if (entry
              case {
                'id': final int id,
                'series_id': final int? seriesId,
                'failed': final bool failed,
              }
              when !books.containsKey(id) &&
                  queue.every((job) => job.id != id)) {
            queue.add((id: id, seriesId: seriesId, failed: failed));
          }
        }
      }
    } on Exception {
      // No queue kept yet, or a file that isn't JSON: nothing is on its way.
    }
    final kept = {for (final job in queue) '${job.id}'};
    try {
      await for (final entry in _staging(owner).list()) {
        if (!kept.contains(_nameOf(entry))) {
          await _deleteQuietly(entry);
        }
      }
    } on FileSystemException {
      // No staging yet, or a file in its way.
      await _deleteQuietly(_staging(owner));
    }
    return (books, series, places, queue);
  }

  /// The newest readable copy of each id in [folder] — its folders are named `<id>-<stamp>` —
  /// deleting every other entry, and the ids [keep] turns away.
  Future<Map<int, T>> _readNewest<T>(
    Directory folder,
    Future<T> Function(Directory copy, int id) readCopy, {
    bool Function(int id)? keep,
  }) async {
    final newest = <int, (int, Directory)>{};
    final leftovers = <FileSystemEntity>[];
    try {
      await for (final entry in folder.list()) {
        final match = _copyName.firstMatch(_nameOf(entry));
        if (entry is! Directory || match == null) {
          leftovers.add(entry);
          continue;
        }
        final id = int.parse(match[1]!);
        final stamp = int.parse(match[2]!);
        final before = newest[id];
        if (before == null || before.$1 < stamp) {
          newest[id] = (stamp, entry);
          if (before != null) {
            leftovers.add(before.$2);
          }
        } else {
          leftovers.add(entry);
        }
      }
    } on FileSystemException {
      // No such folder yet.
    }
    final found = <int, T>{};
    for (final MapEntry(key: id, value: (_, copy)) in newest.entries) {
      if (keep != null && !keep(id)) {
        leftovers.add(copy);
        continue;
      }
      try {
        found[id] = await readCopy(copy, id);
      } on Exception {
        leftovers.add(copy);
      }
    }
    for (final leftover in leftovers) {
      await _deleteQuietly(leftover);
    }
    return found;
  }

  static final _copyName = RegExp(r'^(\d+)-(\d+)$');

  static String _nameOf(FileSystemEntity entity) =>
      entity.uri.pathSegments.lastWhere((part) => part.isNotEmpty);

  Future<StoredBook> _readBook(Directory folder, int id) async {
    final json = jsonDecode(
      await File('${folder.path}/book.json').readAsString(),
    );
    final book = bookFrom(json);
    if (book.id != id) {
      throw const FormatException('Another book in its folder.');
    }
    final details = bookDetailsFrom(json);
    final pages = switch (details.format) {
      BookFormat.cbz || BookFormat.imageComic => pagesFrom(
        jsonDecode(await File('${folder.path}/pages.json').readAsString()),
      ),
      _ => null,
    };
    final tracks = details.format.isAudio
        ? bookTracksFrom(
            jsonDecode(await File('${folder.path}/tracks.json').readAsString()),
          )
        : null;
    return StoredBook._(
      folder: folder,
      book: book,
      details: details,
      pages: pages,
      tracks: tracks,
      hasCover: await File('${folder.path}/cover').exists(),
    );
  }

  Future<StoredSeries> _readSeries(Directory folder, int id) async {
    final series = seriesFrom(
      jsonDecode(await File('${folder.path}/series.json').readAsString()),
    );
    if (series.id != id) {
      throw const FormatException('Another series in its folder.');
    }
    return StoredSeries._(
      folder: folder,
      series: series,
      hasCover: await File('${folder.path}/cover').exists(),
    );
  }

  /// Downloads [books] one after another, after those already asked for: each that isn't stored
  /// or on its way, and again each whose download failed. [seriesId] names the series they were
  /// asked for from.
  void download(Iterable<Book> books, {int? seriesId}) {
    if (!_ready) {
      return;
    }
    for (final book in books) {
      final job = _jobs[book.id];
      if (_books.containsKey(book.id) ||
          book.format == BookFormat.unsupported ||
          (job != null && job.phase != DownloadPhase.failed)) {
        continue;
      }
      // Asked again, a failed one goes to the end of the queue.
      _jobs.remove(book.id);
      _jobs[book.id] = DownloadJob._(book.id, seriesId);
    }
    _notify();
    _writeQueue();
    unawaited(_run());
  }

  /// Stops the download of the book [bookId], or takes it off the queue, and deletes what it
  /// fetched.
  void cancel(int bookId) {
    final job = _jobs.remove(bookId);
    if (job == null) {
      return;
    }
    job
      .._dropped = true
      .._stop();
    final owner = _owner;
    // A running download deletes its own folder once it has stopped writing to it.
    if (owner != null && !identical(_running, job)) {
      _unattended(
        () => _onDisk(() => _deleteQuietly(_bookStaging(owner, bookId))),
      );
    }
    _notify();
    _writeQueue();
  }

  Future<void> _run() async {
    if (_running != null) {
      return;
    }
    while (!_disposed) {
      final owner = _owner;
      final job = _jobs.values
          .where((job) => job.phase == DownloadPhase.waiting)
          .firstOrNull;
      if (owner == null || job == null) {
        return;
      }
      _running = job;
      job._phase = DownloadPhase.running;
      _notify();
      try {
        final stored = await _fetch(job, owner);
        if (owner == _owner) {
          // Moved among the downloads, it is one, whatever stopped it after.
          _jobs.remove(job.bookId);
          _books[stored.id] = stored;
        }
      } on DownloadCancelled {
        // Taken off the queue by whatever stopped it.
      } on _BookGone {
        if (identical(_jobs[job.bookId], job)) {
          _jobs.remove(job.bookId);
        }
      } on Exception catch (error) {
        if (identical(_jobs[job.bookId], job)) {
          job
            .._phase = DownloadPhase.failed
            .._failure = error;
        }
      } finally {
        _running = null;
      }
      _notify();
      _writeQueue();
    }
  }

  /// Downloads [job]'s book into its folder in `staging/`, then moves it among the downloads.
  /// What it fetched stays there when it fails or the app stops it, for the next attempt to go on
  /// from; a stop by the user deletes it, and so does a book the server no longer has.
  Future<StoredBook> _fetch(DownloadJob job, _Owner owner) async {
    final id = job.bookId;
    final staging = _bookStaging(owner, id);
    try {
      final Object? answer;
      try {
        answer = await _session.authorized(
          (api, sessionToken) => BrowseApi(api).bookAnswer(id, sessionToken),
        );
      } on ApiException catch (error) {
        throw error.status == 404 ? const _BookGone() : error;
      }
      final details = bookDetailsFrom(answer);
      if (answer is! Map<String, Object?>) {
        throw const FormatException('Not a book.');
      }
      final json = {...answer, 'id': id};
      job._check();
      job._seriesId = details.seriesId;
      final Object? list = switch (details.format) {
        BookFormat.cbz || BookFormat.imageComic => await _session.authorized(
          (api, sessionToken) => BrowseApi(api).pagesAnswer(id, sessionToken),
        ),
        BookFormat.audio || BookFormat.audioFolder => await _session.authorized(
          (api, sessionToken) => BrowseApi(api).tracksAnswer(id, sessionToken),
        ),
        BookFormat.pdf || BookFormat.epub => null,
        BookFormat.unsupported => throw const FormatException(
          'No reader for this book.',
        ),
      };
      final pages = details.format.isAudio || list == null
          ? null
          : pagesFrom(list);
      final tracks = details.format.isAudio ? bookTracksFrom(list) : null;
      job._check();
      await _prepare(owner, staging, {
        'last_modified': answer['last_modified'],
        'file_size': answer['file_size'],
        'parts': list,
      });
      switch ((pages, tracks)) {
        case (final pages?, _):
          await File('${staging.path}/pages.json')
              .writeAsString(jsonEncode(list));
          await _fetchParts(job, Directory('${staging.path}/pages'), [
            for (final page in pages) (page.number, pagePath(id, page.number)),
          ]);
        case (_, final tracks?):
          await File('${staging.path}/tracks.json')
              .writeAsString(jsonEncode(list));
          if (details.format == BookFormat.audio) {
            await _fetchWhole(job, staging, details);
          } else {
            await _fetchParts(job, Directory('${staging.path}/tracks'), [
              for (final track in tracks.tracks)
                (track.number, trackPath(id, track.number)),
            ]);
          }
        case _:
          await _fetchWhole(job, staging, details);
      }
      final hasCover = await _fetchCover(
        coverPath(CoverKind.book, id),
        File('${staging.path}/cover'),
        job,
      );
      final seriesId = details.seriesId;
      if (seriesId != null && !_series.containsKey(seriesId)) {
        await _fetchSeries(seriesId, owner, job);
      }
      await File('${staging.path}/book.json')
          .writeAsString(jsonEncode(json), flush: true);
      job._check();
      return await _onDisk(() async {
        if (owner != _owner) {
          throw const DownloadCancelled();
        }
        job._check();
        await File('${staging.path}/version.json').delete();
        final books = _booksFolder(owner);
        await books.create(recursive: true);
        final moved = await staging.rename(
          '${books.path}/$id-${_clock().microsecondsSinceEpoch}',
        );
        return StoredBook._(
          folder: moved,
          book: bookFrom(json),
          details: details,
          pages: pages,
          tracks: tracks,
          hasCover: hasCover,
        );
      });
    } on Object catch (error) {
      if (job._dropped || error is _BookGone) {
        await _deleteQuietly(staging);
      }
      rethrow;
    }
  }

  /// Makes [staging] ready for the book [version] describes: what an earlier attempt left there is
  /// kept while it was fetched from the same version, and deleted otherwise.
  Future<void> _prepare(
    _Owner owner,
    Directory staging,
    Map<String, Object?> version,
  ) => _onDisk(() async {
    if (owner != _owner) {
      throw const DownloadCancelled();
    }
    final file = File('${staging.path}/version.json');
    final wanted = jsonEncode(version);
    try {
      if (await file.readAsString() == wanted) {
        return;
      }
    } on FileSystemException {
      // Nothing fetched yet.
    }
    await _deleteQuietly(staging);
    await staging.create(recursive: true);
    await file.writeAsString(wanted, flush: true);
  });

  /// Fetches [job]'s book's whole file into [staging], counting up in its size, unless it is
  /// there whole already.
  Future<void> _fetchWhole(
    DownloadJob job,
    Directory staging,
    BookDetails details,
  ) async {
    final file = File('${staging.path}/file');
    if (await _isWhole(file)) {
      return;
    }
    await _session.authorized(
      (api, sessionToken) => api.download(
        bookFilePath(job.bookId),
        file,
        bearer: sessionToken,
        cancel: job._cancel.future,
        resume: true,
        onProgress: (received, total) =>
            _progress(job, received, total ?? details.fileSize),
      ),
    );
  }

  /// Fetches [job]'s book's [parts] — a CBZ's pages, an audio book's tracks — one after another,
  /// each from its path on the server into [folder] under its number, but for those there whole
  /// already; each counts up as an equal share of the whole.
  Future<void> _fetchParts(
    DownloadJob job,
    Directory folder,
    List<(int, String)> parts,
  ) async {
    await folder.create();
    for (final (index, (number, path)) in parts.indexed) {
      final file = File('${folder.path}/$number');
      if (!await _isWhole(file)) {
        await _session.authorized(
          (api, sessionToken) => api.download(
            path,
            file,
            bearer: sessionToken,
            cancel: job._cancel.future,
            resume: true,
            onProgress: (received, total) => _progress(
              job,
              index * 1000 +
                  (total == null || total == 0 ? 0 : received * 1000 ~/ total),
              parts.length * 1000,
            ),
          ),
        );
      }
      _progress(job, index + 1, parts.length);
    }
  }

  /// Whether a download with `resume` got [file] whole: it leaves its `.resume` beside it until
  /// then.
  static Future<bool> _isWhole(File file) async =>
      await file.exists() && !await File('${file.path}.resume').exists();

  /// Fetches the cover at [path] into [file]: false when the server sends none, or none arrives.
  Future<bool> _fetchCover(String path, File file, DownloadJob job) async {
    try {
      final bytes = await _session.authorized(
        (api, sessionToken) => api.getBytes(path, bearer: sessionToken),
      );
      job._check();
      await file.writeAsBytes(bytes, flush: true);
      return true;
    } on DownloadCancelled {
      rethrow;
    } on Exception {
      job._check();
      // A book without its cover still reads; its card shows the placeholder.
      return false;
    }
  }

  /// Keeps the series [seriesId]'s own answer and its cover, beside the books of it to come.
  Future<void> _fetchSeries(int seriesId, _Owner owner, DownloadJob job) async {
    final answer = await _session.authorized(
      (api, sessionToken) =>
          BrowseApi(api).seriesAnswer(seriesId, sessionToken),
    );
    final series = seriesFrom(answer);
    job._check();
    final stamp = _clock().microsecondsSinceEpoch;
    final staging = Directory(
      '${_staging(owner).path}/series-$seriesId-$stamp',
    );
    await staging.create(recursive: true);
    try {
      await File('${staging.path}/series.json')
          .writeAsString(jsonEncode(answer), flush: true);
      final hasCover = await _fetchCover(
        coverPath(CoverKind.series, seriesId),
        File('${staging.path}/cover'),
        job,
      );
      await _onDisk(() async {
        if (owner != _owner) {
          throw const DownloadCancelled();
        }
        if (_series.containsKey(seriesId)) {
          await _deleteQuietly(staging);
          return;
        }
        final folder = _seriesFolder(owner);
        await folder.create(recursive: true);
        final moved = await staging.rename('${folder.path}/$seriesId-$stamp');
        _series[seriesId] = StoredSeries._(
          folder: moved,
          series: series,
          hasCover: hasCover,
        );
      });
    } on Object {
      await _deleteQuietly(staging);
      rethrow;
    }
  }

  /// [job] has [done] of [total]: its percent changes once a whole one more has arrived.
  void _progress(DownloadJob job, int done, int? total) {
    final percent = total == null || total <= 0
        ? null
        : (done * 100 ~/ total).clamp(0, 100);
    if (percent == job._percent || !identical(_jobs[job.bookId], job)) {
      return;
    }
    job._percent = percent;
    _notify();
  }

  /// Deletes the downloaded book [bookId] — and its series' folder with the series' last book —
  /// and stops its download if it is on its way. A place waiting for the server still goes.
  Future<void> delete(int bookId) async {
    cancel(bookId);
    final owner = _owner;
    final stored = _books.remove(bookId);
    if (owner == null || stored == null) {
      return;
    }
    final seriesId = stored.seriesId;
    final lastOfSeries =
        seriesId != null &&
            !_books.values.any((book) => book.seriesId == seriesId) &&
            !_jobs.values.any((job) => job.seriesId == seriesId)
        ? _series.remove(seriesId)
        : null;
    if (_places[bookId]?.waiting != true) {
      _places.remove(bookId);
    }
    _notify();
    _writePlaces();
    await _onDisk(() async {
      // Gone first, it no longer counts as a book even where a lock keeps the rest for a while:
      // Windows can't delete a PDF a reader still has open.
      await _deleteQuietly(File('${stored.folder.path}/book.json'));
      await _deleteQuietly(stored.folder);
      if (lastOfSeries != null) {
        await _deleteQuietly(lastOfSeries.folder);
      }
    });
  }

  /// Deletes every downloaded book of the series [seriesId], and stops its downloads on their way.
  Future<void> deleteSeries(int seriesId) async {
    for (final job in [..._jobs.values]) {
      if (job.seriesId == seriesId) {
        cancel(job.bookId);
      }
    }
    // Started together, each comes off the list at once; the files go one after another.
    await Future.wait([
      for (final book in [..._books.values])
        if (book.seriesId == seriesId) delete(book.id),
    ]);
  }

  /// Signs out, then deletes the account's downloads; the places waiting for the server go
  /// first, while it answers.
  Future<void> signOut() async {
    final owner = _owner;
    await sendWaiting();
    await _session.logOut();
    if (owner != null && _root != null) {
      await _onDisk(() => _deleteQuietly(owner.folder));
    }
  }

  /// How many books are downloaded from [server] on this device, by every account.
  Future<int> countOn(Uri server) async {
    if (_root == null) {
      return 0;
    }
    var count = 0;
    try {
      await for (final account in (await _serverFolder(server)).list()) {
        if (account is! Directory) {
          continue;
        }
        try {
          await for (final copy in Directory('${account.path}/books').list()) {
            if (await File('${copy.path}/book.json').exists()) {
              count++;
            }
          }
        } on FileSystemException {
          // An account without books.
        }
      }
    } on FileSystemException {
      // Nothing downloaded from it.
    }
    return count;
  }

  /// Deletes every download from [server], of every account.
  Future<void> deleteServer(Uri server) async {
    if (_root == null) {
      return;
    }
    if (_owner?.server == server) {
      _switchTo(null);
    }
    await _onDisk(() async => _deleteQuietly(await _serverFolder(server)));
  }

  @override
  bool? reached(
    int bookId,
    Place place, {
    bool? finished,
    required DateTime at,
  }) {
    final stored = _books[bookId];
    if (stored == null) {
      return finished;
    }
    final before = _places[bookId];
    final mark =
        finished ?? (before != null && before.waiting ? before.mark : null);
    _places[bookId] = _DevicePlace(
      progress: Progress(
        place: place,
        finished:
            finished ??
            before?.progress.finished ??
            stored.details.progress.finished,
      ),
      at: at,
      waiting: true,
      mark: mark,
    );
    _writePlaces();
    return mark;
  }

  @override
  void settled(int bookId, DateTime at) {
    final place = _places[bookId];
    if (place == null || place.at != at || !place.waiting) {
      return;
    }
    _keep(bookId, place.sent);
  }

  /// The book [bookId]'s details for a reader. A downloaded book's place waiting on the device
  /// goes first, then the server's answer is kept as the device's place; when the server doesn't
  /// answer, the stored details come with the device's place.
  Future<BookDetails> detailsFor(int bookId) async {
    final stored = _books[bookId];
    if (stored == null) {
      return _session.authorized(
        (api, sessionToken) => BrowseApi(api).book(bookId, sessionToken),
      );
    }
    final waiting = _places[bookId];
    if (waiting != null && waiting.waiting && !await _send(bookId, waiting)) {
      return stored.details.withProgress(progressOf(bookId));
    }
    try {
      final details = await _session.authorized(
        (api, sessionToken) => BrowseApi(api).book(bookId, sessionToken),
      );
      final now = _places[bookId];
      if (_books.containsKey(bookId) && (now == null || !now.waiting)) {
        _places[bookId] = _DevicePlace(
          progress: details.progress,
          at: now?.at ?? DateTime.fromMicrosecondsSinceEpoch(0),
        );
        _writePlaces();
      }
      return details;
    } on Exception {
      return stored.details.withProgress(progressOf(bookId));
    }
  }

  /// Sends every place waiting on the device, one at a time, each with when it was reached; stops
  /// at the first the server can't be reached for.
  Future<void> sendWaiting() =>
      _sending ??= _sendAll().whenComplete(() => _sending = null);

  Future<void> _sendAll() async {
    for (final MapEntry(key: bookId, value: place) in [..._places.entries]) {
      if (place.waiting && !await _send(bookId, place)) {
        return;
      }
    }
  }

  /// Sends [place] for the book [bookId]: false when the server can't be reached, or no session is
  /// left, so it still waits.
  Future<bool> _send(int bookId, _DevicePlace place) async {
    final reached = place.progress.place;
    if (reached == null) {
      return true;
    }
    try {
      final stored = await _session.authorized(
        (api, sessionToken) => BrowseApi(api).saveProgress(
          bookId,
          sessionToken,
          place: reached,
          finished: place.mark,
          readAt: place.at,
        ),
      );
      if (identical(_places[bookId], place)) {
        _keep(bookId, _DevicePlace(progress: stored, at: place.at));
      }
      return true;
    } on ConnectionException {
      return false;
    } on SessionEndedException {
      return false;
    } on Exception {
      // Refused for good, such as for a book deleted on the server: nothing would ever take it.
      if (identical(_places[bookId], place)) {
        _keep(bookId, place.sent);
      }
      return true;
    }
  }

  /// Keeps [place] as the book [bookId]'s, while the book is downloaded; a place sent for a book
  /// deleted meanwhile goes.
  void _keep(int bookId, _DevicePlace place) {
    if (_books.containsKey(bookId) || place.waiting) {
      _places[bookId] = place;
    } else {
      _places.remove(bookId);
    }
    _writePlaces();
  }

  void _writePlaces() => _writeWhole(
    _progressFile,
    () => {
      for (final MapEntry(:key, :value) in _places.entries)
        '$key': value.toJson(),
    },
  );

  void _writeQueue() => _writeWhole(
    _queueFile,
    () => [
      for (final job in _jobs.values)
        {
          'id': job.bookId,
          'series_id': job.seriesId,
          'failed': job.phase == DownloadPhase.failed,
        },
    ],
  );

  /// Writes what [json] answers once the disk work asked for before is done to the signed-in
  /// account's file [fileOf] names, whole or not at all.
  void _writeWhole(
    File Function(_Owner owner) fileOf,
    Object? Function() json,
  ) {
    final owner = _owner;
    if (owner == null) {
      return;
    }
    _unattended(
      () => _onDisk(() async {
        if (owner != _owner) {
          return;
        }
        final file = fileOf(owner);
        await file.parent.create(recursive: true);
        final temporary = File('${file.path}.tmp');
        await temporary.writeAsString(jsonEncode(json()), flush: true);
        await temporary.rename(file.path);
      }),
    );
  }

  Future<Directory> _serverFolder(Uri server) async => Directory(
    '${(await _root!()).path}/downloads/${Uri.encodeComponent(server.toString())}',
  );

  Future<File> _accountFile(Uri server) async =>
      File('${(await _serverFolder(server)).path}/account.json');

  Future<Directory> _ownerFolder(Uri server, int userId) async =>
      Directory('${(await _serverFolder(server)).path}/$userId');

  Directory _booksFolder(_Owner owner) =>
      Directory('${owner.folder.path}/books');

  Directory _seriesFolder(_Owner owner) =>
      Directory('${owner.folder.path}/series');

  Directory _staging(_Owner owner) => Directory('${owner.folder.path}/staging');

  Directory _bookStaging(_Owner owner, int bookId) =>
      Directory('${_staging(owner).path}/$bookId');

  File _progressFile(_Owner owner) =>
      File('${owner.folder.path}/progress.json');

  File _queueFile(_Owner owner) => File('${owner.folder.path}/queue.json');

  /// Runs [work] after the disk work asked for before it, unless the controller is gone; a
  /// failure of one never stops the next.
  Future<T> _onDisk<T>(Future<T> Function() work) {
    final done = _disk.then(
      (_) => _disposed ? throw const _Disposed() : work(),
    );
    _disk = done.then((_) {}, onError: (Object _) {});
    return done;
  }

  /// Runs [work] with no one waiting for it: a disk that fails it is left for the next start,
  /// which reads the folder again.
  void _unattended(Future<void> Function() work) => unawaited(
    work().catchError((Object _) {}, test: (error) => error is Exception),
  );

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }
}

/// A download on its way, as the queue keeps it between starts.
typedef _Queued = ({int id, int? seriesId, bool failed});

/// The server no longer has the book a download is for.
class _BookGone implements Exception {
  const _BookGone();
}

/// The controller was disposed before its disk work could run.
class _Disposed implements Exception {
  const _Disposed();
}

/// Deletes [entity], and what is in it; one already gone, or held by another program, stays a
/// leftover the next start sweeps.
Future<void> _deleteQuietly(FileSystemEntity entity) async {
  try {
    await entity.delete(recursive: true);
  } on FileSystemException {
    // Swept at the next start.
  }
}
