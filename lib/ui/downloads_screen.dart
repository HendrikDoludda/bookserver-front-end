import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/book_names.dart';
import 'package:bookserver/ui/books_screen.dart';
import 'package:bookserver/ui/card_menu.dart';
import 'package:bookserver/ui/cover.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/library_sidebar.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/manage/confirm_delete.dart';
import 'package:bookserver/ui/music/album_cover.dart';
import 'package:bookserver/ui/music/album_screen.dart';
import 'package:bookserver/ui/music/music_names.dart';
import 'package:bookserver/ui/music/music_place.dart';
import 'package:bookserver/ui/music/playlist_screen.dart';
import 'package:bookserver/ui/music/playlists_screen.dart';
import 'package:bookserver/ui/readers/open_book.dart';
import 'package:bookserver/ui/shortcuts.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:bookserver/ui/user_menu.dart';
import 'package:material_ui/material_ui.dart';

/// The books downloaded to this device: the series with a downloaded book — by the letter the
/// server lists each under, then by name — then the books in no series, each with its stored
/// cover and the user's progress as the device knows it; then the albums and the playlists, each
/// by name. A series opens its downloaded books, a book its reader, an album or a playlist its
/// tracks; a long press deletes the download. The sidebar beside them, with the [libraries], shows
/// only while they are known.
class DownloadsScreen extends StatelessWidget {
  const DownloadsScreen({
    super.key,
    required this.session,
    required this.catalogs,
    required this.account,
    required this.downloads,
    required this.audiobooks,
    required this.mediaServers,
    this.libraries,
  });

  final SessionController session;
  final CatalogController catalogs;
  final AccountController account;
  final DownloadsController downloads;
  final AudiobookPlayer audiobooks;
  final MediaServersController mediaServers;

  /// The libraries in the sidebar; null while the server doesn't answer.
  final List<Library>? libraries;

  @override
  Widget build(BuildContext context) {
    return ListScreen<_Entry>(
      title: context.t('home.downloads'),
      emptyKey: 'home.downloads_empty',
      reloadKey: 'home.reload',
      reloadInAppBar: false,
      reloadOn: downloads,
      load: () async => _entries(downloads),
      actions: [
        UserMenu(
          session: session,
          catalogs: catalogs,
          account: account,
          downloads: downloads,
          mediaServers: mediaServers,
        ),
      ],
      sidebar: _sidebar(Shortcut.downloads),
      builder: (context, entries) {
        final series = [
          for (final entry in entries)
            if (entry case _SeriesEntry(:final series)) series,
        ];
        final books = [
          for (final entry in entries)
            if (entry case _BookEntry(:final book)) book,
        ];
        final music = [
          for (final entry in entries)
            if (entry case _MusicEntry(:final list)) list,
        ];
        final albums = [
          for (final list in music)
            if (list.album != null) list,
        ];
        final playlists = [
          for (final list in music)
            if (list.playlist != null) list,
        ];
        return CoverSections(
          sections: [
            CoverSection(
              title: context.t('home.downloads_series'),
              itemCount: series.length,
              withDetail: true,
              itemBuilder: (context, index) =>
                  _seriesCard(context, series[index]),
            ),
            CoverSection(
              title: context.t('home.downloads_books'),
              itemCount: books.length,
              itemBuilder: (context, index) => _BookCard(
                session: session,
                account: account,
                downloads: downloads,
                audiobooks: audiobooks,
                book: books[index],
              ),
            ),
            CoverSection(
              title: context.t('music.albums'),
              itemCount: albums.length,
              withDetail: true,
              aspectRatio: Covers.albumAspectRatio,
              itemBuilder: (context, index) =>
                  _albumCard(context, albums[index]),
            ),
            CoverSection.rows(
              title: context.t('music.playlists'),
              itemCount: playlists.length,
              itemBuilder: (context, index) =>
                  _playlistRow(context, playlists[index]),
            ),
          ],
        );
      },
    );
  }

  Widget? _sidebar(Shortcut current) => switch (libraries) {
    null => null,
    final libraries => LibrarySidebar(
      session: session,
      catalogs: catalogs,
      account: account,
      downloads: downloads,
      audiobooks: audiobooks,
      mediaServers: mediaServers,
      libraries: libraries,
      currentShortcut: current,
    ),
  };

  Widget _albumCard(BuildContext context, StoredMusicList list) {
    final album = list.album!;
    final place = MusicPlace.bookServer(
      session: session,
      catalogs: catalogs,
      account: account,
      downloads: downloads,
      audiobooks: audiobooks,
      mediaServers: mediaServers,
    );
    return Builder(
      builder: (cardContext) => CoverCard(
        cover: AlbumCover(
          source: place.source,
          albumKey: album.key,
          hasCover: list.hasCover,
        ),
        name: album.title,
        detail: albumArtistName(context, album),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => AlbumScreen(place: place, album: album),
          ),
        ),
        onLongPress: () => _offerMusicDelete(cardContext, list),
      ),
    );
  }

  Widget _playlistRow(BuildContext context, StoredMusicList list) {
    final playlist = list.playlist!;
    return Builder(
      builder: (rowContext) => ListTile(
        leading: const Icon(Icons.queue_music),
        title: Text(playlist.name),
        subtitle: Text(playlistDetail(context, playlist)),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => PlaylistScreen(
              session: session,
              catalogs: catalogs,
              account: account,
              downloads: downloads,
              audiobooks: audiobooks,
              mediaServers: mediaServers,
              playlist: playlist,
            ),
          ),
        ),
        onLongPress: () => _offerMusicDelete(rowContext, list),
      ),
    );
  }

  /// Offers deleting [list]'s download, after a question.
  Future<void> _offerMusicDelete(
    BuildContext cardContext,
    StoredMusicList list,
  ) async {
    final chosen = await showCardMenu(cardContext, [
      PopupMenuItem(
        value: true,
        child: Text(cardContext.t('browse.download_delete')),
      ),
    ]);
    if (chosen == null || !cardContext.mounted) {
      return;
    }
    if (await confirmDelete(
      cardContext,
      titleKey: 'music.download_delete_question',
      explanationKey: 'music.download_delete_explanation',
      values: {'name': list.name},
    )) {
      await downloads.deleteMusic(list.key);
    }
  }

  Widget _seriesCard(BuildContext context, StoredSeries series) {
    final books = downloads.booksOf(series.series.id).toList();
    final read = finishedShare(
      books.where((book) => downloads.progressOf(book.id).finished).length,
      books.length,
    );
    // Each card is built in its own context: the menu needs the card's.
    return Builder(
      builder: (cardContext) => CoverCard(
        cover: StoredCover(file: series.cover),
        name: series.series.name,
        detail: context.plural('browse.book_count', books.length),
        progress: read.progress,
        finished: read.finished,
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                _DownloadedSeriesScreen(screen: this, series: series.series),
          ),
        ),
        onLongPress: () async {
          final chosen = await showCardMenu(cardContext, [
            PopupMenuItem(
              value: true,
              child: Text(cardContext.t('browse.download_delete')),
            ),
          ]);
          if (chosen == null || !cardContext.mounted) {
            return;
          }
          if (await confirmDelete(
            cardContext,
            titleKey: 'browse.download_delete_question',
            explanationKey: 'browse.download_delete_explanation',
            count: books.length,
          )) {
            await downloads.deleteSeries(series.series.id);
          }
        },
      ),
    );
  }
}

/// The downloaded books of [series], in the server's reading order: by volume, then chapter —
/// a book without either after those with one — then title, then id.
class _DownloadedSeriesScreen extends StatelessWidget {
  const _DownloadedSeriesScreen({required this.screen, required this.series});

  final DownloadsScreen screen;
  final Series series;

  @override
  Widget build(BuildContext context) {
    final downloads = screen.downloads;
    return ListScreen<StoredBook>(
      title: series.name,
      emptyKey: 'home.downloads_empty',
      reloadKey: 'home.reload',
      reloadInAppBar: false,
      reloadOn: downloads,
      load: () async =>
          downloads.booksOf(series.id).toList()..sort(_inReadingOrder),
      actions: [
        UserMenu(
          session: screen.session,
          catalogs: screen.catalogs,
          account: screen.account,
          downloads: downloads,
          mediaServers: screen.mediaServers,
        ),
      ],
      sidebar: screen._sidebar(Shortcut.downloads),
      builder: (context, books) => CoverGrid(
        itemCount: books.length,
        withDetail: books.any((book) => _titleLine(book.book) != null),
        itemBuilder: (context, index) => _BookCard(
          session: screen.session,
          account: screen.account,
          downloads: downloads,
          audiobooks: screen.audiobooks,
          book: books[index],
          detail: _titleLine(books[index].book),
        ),
      ),
    );
  }

  /// A book's display title under the volume or chapter that names it, as a series' screen shows
  /// it.
  static String? _titleLine(Book book) =>
      book.volume == null && book.chapter == null ? null : book.displayTitle;
}

/// A downloaded book's card: its stored cover and the user's progress as the device knows it. A
/// tap opens it in its reader, a long press offers deleting it.
class _BookCard extends StatelessWidget {
  const _BookCard({
    required this.session,
    required this.account,
    required this.downloads,
    required this.audiobooks,
    required this.book,
    this.detail,
  });

  final SessionController session;
  final AccountController account;
  final DownloadsController downloads;
  final AudiobookPlayer audiobooks;
  final StoredBook book;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final progress = downloads.progressOf(book.id);
    // Built in its own context: the menu needs the card's.
    return Builder(
      builder: (cardContext) => CoverCard(
        cover: StoredCover(file: book.cover),
        name: bookName(context, book.book),
        detail: detail,
        progress: readShare(progress),
        finished: progress.finished,
        onTap: () => openBook(
          context,
          session,
          book.book,
          account: account,
          downloads: downloads,
          audiobooks: audiobooks,
        ),
        onLongPress: () async {
          final chosen = await showCardMenu(cardContext, [
            PopupMenuItem(
              value: true,
              child: Text(cardContext.t('browse.download_delete')),
            ),
          ]);
          if (chosen != null) {
            await downloads.delete(book.id);
          }
        },
      ),
    );
  }
}

/// What the Downloads screen lists: a series with a downloaded book, or a book in no series.
sealed class _Entry {
  const _Entry();
}

final class _SeriesEntry extends _Entry {
  const _SeriesEntry(this.series);

  final StoredSeries series;
}

final class _BookEntry extends _Entry {
  const _BookEntry(this.book);

  final StoredBook book;
}

final class _MusicEntry extends _Entry {
  const _MusicEntry(this.list);

  final StoredMusicList list;
}

/// The series with a downloaded book — a book whose series isn't kept counts as in none — then
/// the books in no series, each group in its order; then the albums and playlists by name.
List<_Entry> _entries(DownloadsController downloads) {
  final series = <StoredSeries>[];
  final alone = <StoredBook>[];
  for (final book in downloads.books) {
    final kept = switch (book.seriesId) {
      null => null,
      final id => downloads.storedSeries(id),
    };
    if (kept == null) {
      alone.add(book);
    } else if (!series.contains(kept)) {
      series.add(kept);
    }
  }
  series.sort((a, b) => _byName(a.series, b.series));
  alone.sort(_byTitle);
  final music = [...downloads.musicLists]
    ..sort((a, b) {
      final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      return byName != 0 ? byName : a.id.compareTo(b.id);
    });
  return [
    for (final one in series) _SeriesEntry(one),
    for (final one in alone) _BookEntry(one),
    for (final one in music) _MusicEntry(one),
  ];
}

/// By the letter a series is listed under — `#` before `A` to `Z` — then by name as the server
/// sorts it.
int _byName(Series a, Series b) {
  final byInitial = _initial(a).compareTo(_initial(b));
  if (byInitial != 0) {
    return byInitial;
  }
  final byName = _sortName(a).compareTo(_sortName(b));
  return byName != 0 ? byName : a.id.compareTo(b.id);
}

/// The server's folded name for [series] where its answer has one; else its name lowercased.
String _sortName(Series series) =>
    series.foldedName ?? series.name.toLowerCase();

/// The server's letter for [series] where its answer has one; else `A` to `Z` by its first
/// character, `#` for any other.
String _initial(Series series) {
  if (series.initial case final initial?) {
    return initial;
  }
  // The server drops accents first, which Dart can't without a package: `É` lands under `#`.
  final first = series.name.isEmpty ? '' : series.name[0].toLowerCase();
  return RegExp(r'^[a-z]$').hasMatch(first) ? first.toUpperCase() : '#';
}

int _byTitle(StoredBook a, StoredBook b) {
  final byTitle = a.book.shownTitle.toLowerCase().compareTo(
    b.book.shownTitle.toLowerCase(),
  );
  return byTitle != 0 ? byTitle : a.id.compareTo(b.id);
}

/// The server's reading order (`BOOK_READING_ORDER`): volume, then chapter, a book without one
/// after those with one, then title, then id.
int _inReadingOrder(StoredBook a, StoredBook b) {
  int numbers(num? x, num? y) => switch ((x, y)) {
    (null, null) => 0,
    (null, _) => 1,
    (_, null) => -1,
    (final x?, final y?) => x.compareTo(y),
  };
  for (final compared in [
    numbers(a.book.volume, b.book.volume),
    numbers(a.book.chapter, b.book.chapter),
    _noCase(a.book.title).compareTo(_noCase(b.book.title)),
    a.id.compareTo(b.id),
  ]) {
    if (compared != 0) {
      return compared;
    }
  }
  return 0;
}

/// [text] as SQLite's `NOCASE` compares it: only `A` to `Z` folded.
String _noCase(String text) => text.replaceAllMapped(
  RegExp('[A-Z]'),
  (letter) => letter[0]!.toLowerCase(),
);
