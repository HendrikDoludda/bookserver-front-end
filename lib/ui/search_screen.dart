import 'dart:async';

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/session_controller.dart';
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
import 'package:bookserver/ui/notice.dart';
import 'package:bookserver/ui/open_series.dart';
import 'package:bookserver/ui/readers/open_book.dart';
import 'package:bookserver/ui/series_menu.dart';
import 'package:bookserver/ui/user_menu.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// The server's limit: a longer query is refused.
const _maxQueryChars = 200;

// Long enough that a word typed in one go is searched once, short enough to feel immediate.
const _pause = Duration(milliseconds: 300);

/// A search across the server's libraries: what the field holds is searched once typing pauses,
/// and the series and the books it finds show in sections of their own. A series opens in the
/// first of its libraries the app knows, a book in its reader; the results load again when either
/// closes. An answer that comes after a newer search started is dropped.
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
        _errorKey = null;
        _busy = false;
      });
      return;
    }
    setState(() => _busy = true);
    try {
      final results = await widget.session.authorized(
        (api, token) => BrowseApi(api).search(query, token),
      );
      if (mounted && search == _searches) {
        setState(() {
          _results = results;
          _errorKey = null;
          _busy = false;
        });
      }
    } on Exception catch (error) {
      if (mounted && search == _searches) {
        setState(() {
          _errorKey = errorTextKey(error, CatalogScope.of(context));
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

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final errorKey = _errorKey;
    final results = _results;
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _query,
          autofocus: true,
          textInputAction: TextInputAction.search,
          inputFormatters: [LengthLimitingTextInputFormatter(_maxQueryChars)],
          decoration: InputDecoration(
            hintText: context.t('browse.search_field'),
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
          else if (results != null &&
              results.series.isEmpty &&
              results.books.isEmpty)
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
