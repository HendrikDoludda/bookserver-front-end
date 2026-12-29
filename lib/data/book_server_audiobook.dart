import 'dart:typed_data';

import 'package:bookserver/data/audiobook_source.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/progress_saver.dart';
import 'package:bookserver/data/session_controller.dart';

/// The book server's audio book [book], asked for with [session]; one kept in [downloads] plays
/// from its files, its place kept there as well.
class BookServerAudiobook implements Audiobook {
  const BookServerAudiobook(this.session, this.book, {this.downloads});

  final SessionController session;
  final Book book;
  final DownloadsController? downloads;

  @override
  Object get id => (
    switch (session.stage) {
      LoggedIn(:final server) => server,
      _ => null,
    },
    book.id,
  );

  @override
  String get key => '${book.id}';

  @override
  String get title => book.shownTitle;

  @override
  String? get author => book.author;

  @override
  String? get series => book.seriesName;

  @override
  Future<AudiobookContents> load() async {
    final stored = switch (downloads?.stored(book.id)) {
      final copy? when copy.tracks != null => copy,
      _ => null,
    };
    final asked = _details();
    final BookTracks tracks =
        stored?.tracks ??
        await session.authorized(
          (api, sessionToken) => BrowseApi(api).tracksOf(book.id, sessionToken),
        );
    final details = await asked;
    return AudiobookContents(
      tracks: [
        for (final track in tracks.tracks)
          (
            path:
                stored?.trackFile(track.number).path ??
                trackPath(book.id, track.number),
            durationMs: track.durationMs,
          ),
      ],
      chapters: tracks.chapters,
      fetch: stored != null
          ? null
          : (method, path, {range, abort}) => session.authorized(
              (api, sessionToken) => api.stream(
                path,
                bearer: sessionToken,
                headers: {'range': ?range},
              ),
            ),
      durationMs: details?.durationMs,
      place: details == null ? null : _Place(this, details.progress),
    );
  }

  /// Its details, for the user's place in it — a stored copy's from the device when the server
  /// doesn't answer; null when they don't come.
  Future<BookDetails?> _details() async {
    try {
      return await (downloads?.detailsFor(book.id) ??
          session.authorized(
            (api, sessionToken) => BrowseApi(api).book(book.id, sessionToken),
          ));
    } on Exception {
      return null;
    }
  }

  @override
  Future<Uint8List> cover({required int width}) async =>
      await downloads?.stored(book.id)?.cover?.readAsBytes() ??
      await session.authorized(
        (api, sessionToken) => api.getBytes(
          coverPath(CoverKind.book, book.id),
          bearer: sessionToken,
        ),
      );

  @override
  Future<BookServerAudiobook?> next() async {
    final next = await session.authorized(
      (api, sessionToken) => BrowseApi(api).nextBook(book.id, sessionToken),
    );
    return next == null
        ? null
        : BookServerAudiobook(session, next, downloads: downloads);
  }
}

class _Place implements AudiobookPlace {
  const _Place(this._book, this._progress);

  final BookServerAudiobook _book;
  final Progress _progress;

  @override
  int openAt(int total) => _progress.openAt(total);

  @override
  PlaceKeeper keep(Place opening) => ProgressSaver(
    session: _book.session,
    bookId: _book.book.id,
    opening: opening,
    restarting: _progress.finished,
    local: _book.downloads,
  );
}
