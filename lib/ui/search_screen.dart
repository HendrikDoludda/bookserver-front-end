import 'dart:async';

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/music_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/data/video_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/book_menu.dart';
import 'package:bookserver/ui/book_names.dart';
import 'package:bookserver/ui/books_screen.dart';
import 'package:bookserver/ui/continue_series.dart';
import 'package:bookserver/ui/cover.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/download_badge.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/media/media_item_grid.dart';
import 'package:bookserver/ui/media/media_place.dart';
import 'package:bookserver/ui/modules_scope.dart';
import 'package:bookserver/ui/music/album_card.dart';
import 'package:bookserver/ui/music/album_cover.dart';
import 'package:bookserver/ui/music/artist_screen.dart';
import 'package:bookserver/ui/music/music_library_screen.dart';
import 'package:bookserver/ui/music/music_menu.dart';
import 'package:bookserver/ui/music/music_place.dart';
import 'package:bookserver/ui/music/track_row.dart';
import 'package:bookserver/ui/notice.dart';
import 'package:bookserver/ui/open_series.dart';
import 'package:bookserver/ui/readers/open_book.dart';
import 'package:bookserver/ui/series_menu.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:bookserver/ui/user_menu.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// The server's limit: a longer query is refused.
const _maxQueryChars = 200;

// Long enough that a word typed in one go is searched once, short enough to feel immediate.
const _pause = Duration(milliseconds: 300);

/// A search across the server's libraries: what the field holds is searched once typing pauses,
/// and the series and the books it finds show in sections of their own, then the artists, albums
/// and tracks, and the book server's own movies, shows and episodes — each module's while it is
/// switched on. A series opens in the first of its
/// libraries the app knows, a book in its reader, an artist or an album its screen, and a track
/// plays; a movie, a show or an episode opens its page. The results load again when a series, a
/// book or a video closes. An answer that comes after a
/// newer search started is dropped.
class SearchScreen extends StatefulWidget {
  const SearchScreen({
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

  /// The libraries the screen it was opened from loaded; without them, they load when a series is
  /// opened.
  final List<Library>? libraries;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _query = TextEditingController();
  Timer? _waiting;

  /// Counts the searches: an answer to any but the latest is dropped.
  var _searches = 0;
  var _busy = false;

  /// The latest search's answer; null before the first, and while the field is empty.
  SearchResults? _results;

  /// Music's part of it, while music is switched on.
  MusicSearchResults? _music;

  /// Video's part of it, while video is switched on.
  VideoSearchResults? _video;

  /// What the latest search failed with, as a catalog key.
  String? _errorKey;

  late List<Library>? _libraries = widget.libraries;

  @override
  void dispose() {
    _waiting?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _typed(String _) {
    _waiting?.cancel();
    _waiting = Timer(_pause, _search);
  }

  /// Searches what the field holds now; an empty field shows nothing and asks the server nothing.
  Future<void> _search() async {
    _waiting?.cancel();
    final search = ++_searches;
    final query = _query.text.trim();
    if (query.isEmpty) {
      setState(() {
        _results = null;
        _music = null;
        _video = null;
        _errorKey = null;
        _busy = false;
      });
      return;
    }
    setState(() => _busy = true);
    final modules = ModulesScope.read(context);
    final session = widget.session;
    try {
      final (results, music, video) = await (
        modules.isOn('books')
            ? session.authorized(
                (api, token) => BrowseApi(api).search(query, token),
              )
            : Future.value(const SearchResults(series: [], books: [])),
        modules.isOn('music')
            ? session.authorized<MusicSearchResults?>(
                (api, token) => MusicApi(api).search(query, token),
              )
            : Future<MusicSearchResults?>.value(),
        modules.isOn('video')
            ? session.authorized<VideoSearchResults?>(
                (api, token) => VideoApi(api).search(query, token),
              )
            : Future<VideoSearchResults?>.value(),
      ).wait;
      if (mounted && search == _searches) {
        setState(() {
          _results = results;
          _music = music;
          _video = video;
          _errorKey = null;
          _busy = false;
        });
      }
    } on ParallelWaitError<
      Object?,
      (AsyncError?, AsyncError?, AsyncError?)
    > catch (failed) {
      final (books, music, video) = failed.errors;
      final error = (books ?? music ?? video)?.error;
      if (mounted && search == _searches) {
        setState(() {
          _errorKey = switch (error) {
            final Exception error => errorTextKey(
              error,
              CatalogScope.of(context),
            ),
            _ => 'connection.unreachable',
          };
          _busy = false;
        });
      }
    }
  }

  void _searchAgain() {
    if (mounted) {
      unawaited(_search());
    }
  }

  Future<void> _read(Book book) async {
    await openBook(
      context,
      widget.session,
      book,
      account: widget.account,
      downloads: widget.downloads,
      audiobooks: widget.audiobooks,
    );
    _searchAgain();
  }

  Future<void> _open(Series series) async {
    final libraries = await openSeries(
      context,
      session: widget.session,
      catalogs: widget.catalogs,
      account: widget.account,
      downloads: widget.downloads,
      audiobooks: widget.audiobooks,
      mediaServers: widget.mediaServers,
      series: series,
      libraries: _libraries,
    );
    if (libraries != null) {
      _libraries = libraries;
      _searchAgain();
    }
  }

  List<CoverSection> _musicSections(
    BuildContext context,
    MusicSearchResults music,
  ) {
    final player = widget.audiobooks;
    final place = MusicPlace.bookServer(
      session: widget.session,
      catalogs: widget.catalogs,
      account: widget.account,
      downloads: widget.downloads,
      audiobooks: player,
      mediaServers: widget.mediaServers,
    );
    return [
      CoverSection(
        title: context.t('music.artists'),
        itemCount: music.artists.length,
        withDetail: true,
        aspectRatio: Covers.albumAspectRatio,
        itemBuilder: (context, index) {
          final artist = music.artists[index];
          return CoverCard(
            cover: const ArtistPicture(),
            name: artist.name,
            detail: context.plural('music.album_count', artist.albumCount),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ArtistScreen(place: place, artist: artist),
              ),
            ),
          );
        },
      ),
      CoverSection(
        title: context.t('music.albums'),
        itemCount: music.albums.length,
        withDetail: true,
        aspectRatio: Covers.albumAspectRatio,
        itemBuilder: (context, index) => AlbumCard(
          place: place,
          album: music.albums[index],
          onDetailsChanged: _searchAgain,
        ),
      ),
      CoverSection.rows(
        title: context.t('music.tracks'),
        itemCount: music.tracks.length,
        itemBuilder: (context, index) {
          final track = music.tracks[index];
          return ListenableBuilder(
            listenable: player,
            builder: (context, _) => TrackRow(
              track: track,
              leading: SizedBox(
                width: 40,
                child: AlbumCover(
                  source: place.source,
                  albumKey: track.albumKey,
                ),
              ),
              playing: player.isPlaying(track, place.source),
              onTap: () =>
                  unawaited(player.playTracks([track], from: place.source)),
              onMore: (anchor) => offerMusicMenu(
                anchor,
                source: place.source,
                player: player,
                load: () async => [track],
              ),
            ),
          );
        },
      ),
    ];
  }

  List<CoverSection> _videoSections(
    BuildContext context,
    VideoSearchResults video,
  ) {
    final bookServer = widget.mediaServers.bookServer;
    if (bookServer == null) {
      return const [];
    }
    final place = MediaPlace(
      session: widget.session,
      catalogs: widget.catalogs,
      account: widget.account,
      downloads: widget.downloads,
      audiobooks: widget.audiobooks,
      mediaServers: widget.mediaServers,
      record: bookServer,
    );
    CoverSection section(
      String titleKey,
      List<MediaItem> items, {
      double aspectRatio = Covers.aspectRatio,
    }) => CoverSection(
      title: context.t(titleKey),
      itemCount: items.length,
      withDetail: true,
      aspectRatio: aspectRatio,
      itemBuilder: (_, index) => mediaPageCard(
        this.context,
        place,
        items[index],
        onChanged: _searchAgain,
      ),
    );
    return [
      section('media.search_movies', video.movies),
      section('media.search_shows', video.shows),
      section(
        'media.episodes',
        video.episodes,
        aspectRatio: Covers.videoAspectRatio,
      ),
    ];
  }

  /// What the field's hint names: what the first module switched on searches.
  String _fieldKey(BuildContext context) {
    final modules = ModulesScope.of(context);
    return modules.isOn('books')
        ? 'browse.search_field'
        : modules.isOn('music')
        ? 'music.search'
        : 'media.search_field';
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final errorKey = _errorKey;
    final results = _results;
    final music = _music;
    final video = _video;
    final nothing =
        results != null &&
        results.series.isEmpty &&
        results.books.isEmpty &&
        (music?.isEmpty ?? true) &&
        (video?.isEmpty ?? true);
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _query,
          autofocus: true,
          textInputAction: TextInputAction.search,
          inputFormatters: [LengthLimitingTextInputFormatter(_maxQueryChars)],
          decoration: InputDecoration(
            hintText: context.t(_fieldKey(context)),
            border: InputBorder.none,
          ),
          onChanged: _typed,
          onSubmitted: (_) => _search(),
        ),
        actions: [
          UserMenu(
            session: session,
            catalogs: widget.catalogs,
            account: widget.account,
            downloads: widget.downloads,
            mediaServers: widget.mediaServers,
          ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (errorKey != null)
            Notice(
              text: context.t(errorKey),
              color: Theme.of(context).colorScheme.error,
            )
          else if (nothing)
            Notice(text: context.t('browse.search_none'))
          else if (results != null)
            CoverSections(
              sections: [
                CoverSection(
                  title: context.t('browse.search_series'),
                  itemCount: results.series.length,
                  withDetail: true,
                  itemBuilder: (context, index) {
                    final series = results.series[index];
                    final read = finishedShare(
                      series.finishedCount,
                      series.bookCount,
                    );
                    // Each card is built in its own context: the menu needs the card's.
                    return Builder(
                      builder: (cardContext) => CoverCard(
                        cover: Cover(
                          session: session,
                          kind: CoverKind.series,
                          id: series.id,
                        ),
                        name: series.name,
                        detail: context.plural(
                          'browse.book_count',
                          series.bookCount,
                        ),
                        progress: read.progress,
                        finished: read.finished,
                        badge: DownloadBadge.series(
                          downloads: widget.downloads,
                          seriesId: series.id,
                        ),
                        onTap: () => _open(series),
                        onLongPress: () => offerSeriesMenu(
                          cardContext,
                          session,
                          series,
                          isAdmin: widget.account.isAdmin,
                          onChanged: _searchAgain,
                          downloads: widget.downloads,
                        ),
                        action: continueSeries(
                          this.context,
                          session: session,
                          seriesId: series.id,
                          account: widget.account,
                          downloads: widget.downloads,
                          audiobooks: widget.audiobooks,
                          onClosed: _searchAgain,
                        ),
                      ),
                    );
                  },
                ),
                CoverSection(
                  title: context.t('browse.search_books'),
                  itemCount: results.books.length,
                  withDetail: true,
                  itemBuilder: (context, index) {
                    final book = results.books[index];
                    return Builder(
                      builder: (cardContext) => CoverCard(
                        cover: Cover(
                          session: session,
                          kind: CoverKind.book,
                          id: book.id,
                        ),
                        name: bookName(context, book),
                        detail: book.seriesName,
                        progress: readShare(book.progress),
                        finished: book.progress.finished,
                        badge: DownloadBadge.book(
                          downloads: widget.downloads,
                          bookId: book.id,
                        ),
                        onTap: () => _read(book),
                        onLongPress: () => offerBookMenu(
                          cardContext,
                          session,
                          book,
                          isAdmin: widget.account.isAdmin,
                          onChanged: _searchAgain,
                          downloads: widget.downloads,
                        ),
                      ),
                    );
                  },
                ),
                if (music != null) ..._musicSections(context, music),
                if (video != null) ..._videoSections(context, video),
              ],
            ),
          if (_busy)
            const Align(
              alignment: Alignment.topCenter,
              child: LinearProgressIndicator(),
            ),
        ],
      ),
    );
  }
}
