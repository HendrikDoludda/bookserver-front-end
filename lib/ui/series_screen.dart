import 'dart:async';

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/a_to_z_bar.dart';
import 'package:bookserver/ui/books_screen.dart';
import 'package:bookserver/ui/continue_series.dart';
import 'package:bookserver/ui/count_line.dart';
import 'package:bookserver/ui/cover.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/download_badge.dart';
import 'package:bookserver/ui/filter_bar.dart';
import 'package:bookserver/ui/library_sidebar.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/preferences_scope.dart';
import 'package:bookserver/ui/search_screen.dart';
import 'package:bookserver/ui/series_menu.dart';
import 'package:bookserver/ui/user_menu.dart';
import 'package:material_ui/material_ui.dart';

/// A library's series, in the order the device keeps and through the filters chosen while the
/// screen is open, with the [libraries] to switch to beside them, and the A–Z bar beside them while
/// they come by name. Each shows how many of its books the user has read; a long press on one puts
/// it on the user's plan to read or takes it off, and lets an admin edit it.
class SeriesScreen extends StatefulWidget {
  const SeriesScreen({
    super.key,
    required this.session,
    required this.catalogs,
    required this.account,
    required this.downloads,
    required this.audiobooks,
    required this.mediaServers,
    required this.library,
    required this.libraries,
  });

  final SessionController session;
  final CatalogController catalogs;
  final AccountController account;
  final DownloadsController downloads;
  final AudiobookPlayer audiobooks;
  final MediaServersController mediaServers;
  final Library library;

  /// Every library, as the library grid loaded them.
  final List<Library> libraries;

  @override
  State<SeriesScreen> createState() => _SeriesScreenState();
}

class _SeriesScreenState extends State<SeriesScreen> {
  /// Loads the series again, keeping them on screen: a series' books were open, or another order
  /// or filter was chosen.
  final _reloads = ValueNotifier(0);

  late PreferencesController _preferences;
  var _filters = SeriesFilters.none;

  /// The library's tags and authors.
  late final _choices =
      FilterValues<({List<String> tags, List<String> authors})>(
        () => widget.session.authorized((api, token) async {
          final browse = BrowseApi(api);
          return (
            tags: await browse.libraryTags(widget.library.id, token),
            authors: await browse.libraryAuthors(widget.library.id, token),
          );
        }),
      );

  /// Jumps to a series from the A–Z bar.
  final _grid = CoverGridController();

  /// The list the A–Z bar's letters were last found in, and each letter's first series in it.
  List<Series>? _lettered;
  var _firstIndex = const <String, int>{};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _preferences = PreferencesScope.of(context);
  }

  @override
  void dispose() {
    _reloads.dispose();
    _choices.dispose();
    _grid.dispose();
    super.dispose();
  }

  /// Each letter's first series in [series], found once for each list loaded.
  Map<String, int> _firstIndexIn(List<Series> series) {
    if (!identical(series, _lettered)) {
      final firstIndex = <String, int>{};
      for (final (index, one) in series.indexed) {
        if (one.initial case final initial?) {
          firstIndex.putIfAbsent(initial, () => index);
        }
      }
      _lettered = series;
      _firstIndex = firstIndex;
    }
    return _firstIndex;
  }

  /// [grid], with the A–Z bar beside it while the [series] come by name, either way, and each has
  /// its letter: on the hand's side on a phone or tablet, on the right on a desktop.
  Widget _withLetters(Widget grid, List<Series> series) {
    final preferences = _preferences.preferences;
    if (preferences.seriesOrder != SeriesOrder.name ||
        series.any((one) => one.initial == null)) {
      return grid;
    }
    return BesideLetters(
      grid: grid,
      handedness: preferences.handedness,
      bar: AToZBar(
        firstIndex: _firstIndexIn(series),
        onJump: _grid.jumpToIndex,
        reversed: preferences.seriesDirection == SortDirection.descending,
      ),
    );
  }

  void _order(SeriesOrder order) {
    unawaited(_preferences.setSeriesOrder(order));
    _reloads.value++;
  }

  void _direct(SortDirection direction) {
    unawaited(_preferences.setSeriesDirection(direction));
    _reloads.value++;
  }

  void _filter(SeriesFilters filters) {
    setState(() => _filters = filters);
    _reloads.value++;
  }

  Widget _filterBar(BuildContext context) {
    final preferences = _preferences.preferences;
    final choices = _choices.values;
    return FilterBar(
      onClear: _filters.any ? () => _filter(SeriesFilters.none) : null,
      children: [
        OrderChoice<SeriesOrder>(
          values: SeriesOrder.values,
          labelOf: (order) => context.t(switch (order) {
            SeriesOrder.name => 'browse.sort_name',
            SeriesOrder.added => 'browse.sort_added',
            SeriesOrder.year => 'browse.sort_year',
            SeriesOrder.books => booksHeadingKey(widget.library.type),
            SeriesOrder.score => 'browse.sort_score',
            SeriesOrder.myScore => 'browse.sort_my_score',
            SeriesOrder.modified => 'browse.sort_modified',
          }),
          order: preferences.seriesOrder,
          direction: preferences.seriesDirection,
          onOrder: _order,
          onDirection: _direct,
        ),
        ReadChoice(
          chosen: _filters.read,
          onChosen: (read) => _filter(_filters.withRead(read)),
        ),
        FilterChoice<String>(
          name: context.t('browse.tag'),
          values: choices?.tags ?? const [],
          labelOf: (tag) => tag,
          chosen: _filters.tag,
          onChosen: (tag) => _filter(_filters.withTag(tag)),
        ),
        FilterChoice<String>(
          name: context.t('browse.author'),
          values: choices?.authors ?? const [],
          labelOf: (author) => author,
          chosen: _filters.author,
          onChosen: (author) => _filter(_filters.withAuthor(author)),
        ),
      ],
    );
  }

  Future<void> _open(Series series) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BooksScreen(
          session: widget.session,
          catalogs: widget.catalogs,
          account: widget.account,
          downloads: widget.downloads,
          audiobooks: widget.audiobooks,
          mediaServers: widget.mediaServers,
          library: widget.library,
          libraries: widget.libraries,
          series: series,
        ),
      ),
    );
    if (mounted) {
      _reloads.value++;
    }
  }

  void _reload() {
    if (mounted) {
      _reloads.value++;
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final filtered = _filters.any;
    return ListScreen<Series>(
      title: widget.library.name,
      emptyKey: filtered ? 'browse.series_none_match' : 'browse.series_empty',
      emptyAction: filtered
          ? TextButton(
              onPressed: () => _filter(SeriesFilters.none),
              child: Text(context.t('browse.clear_filters')),
            )
          : null,
      reloadKey: 'browse.reload',
      reloadOn: _reloads,
      // Reads the order and the filters when it runs: a change reloads before this screen builds
      // again.
      load: () {
        final preferences = _preferences.preferences;
        final (order, direction) = (
          preferences.seriesOrder,
          preferences.seriesDirection,
        );
        _choices.listLoads((order, direction, _filters));
        return session.authorized(
          (api, sessionToken) => BrowseApi(api).seriesOf(
            widget.library.id,
            sessionToken,
            order: order,
            direction: direction,
            filters: _filters,
          ),
        );
      },
      above: ListenableBuilder(
        listenable: _choices,
        builder: (context, _) => _filterBar(context),
      ),
      actions: [
        IconButton(
          icon: const Icon(Icons.search),
          tooltip: context.t('browse.search'),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => SearchScreen(
                session: session,
                catalogs: widget.catalogs,
                account: widget.account,
                downloads: widget.downloads,
                audiobooks: widget.audiobooks,
                mediaServers: widget.mediaServers,
                libraries: widget.libraries,
              ),
            ),
          ),
        ),
        UserMenu(
          session: session,
          catalogs: widget.catalogs,
          account: widget.account,
          downloads: widget.downloads,
          mediaServers: widget.mediaServers,
        ),
      ],
      sidebar: LibrarySidebar(
        session: session,
        catalogs: widget.catalogs,
        account: widget.account,
        downloads: widget.downloads,
        audiobooks: widget.audiobooks,
        mediaServers: widget.mediaServers,
        libraries: widget.libraries,
        current: widget.library,
      ),
      builder: (context, series) => _withLetters(
        withCountLine(
          [
            context.plural('browse.series_count', series.length),
            context.plural(
              'browse.book_count',
              series.fold(0, (books, one) => books + one.bookCount),
            ),
          ].join(' · '),
          CoverGrid(
            controller: _grid,
            itemCount: series.length,
            withDetail: true,
            itemBuilder: (context, index) {
              final one = series[index];
              final read = finishedShare(one.finishedCount, one.bookCount);
              // The grid builds every card in its own context: the menu needs the card's.
              return Builder(
                builder: (cardContext) => CoverCard(
                  cover: Cover(
                    session: session,
                    kind: CoverKind.series,
                    id: one.id,
                  ),
                  name: one.name,
                  detail: context.plural('browse.book_count', one.bookCount),
                  progress: read.progress,
                  finished: read.finished,
                  badge: DownloadBadge.series(
                    downloads: widget.downloads,
                    seriesId: one.id,
                  ),
                  onTap: () => _open(one),
                  onLongPress: () => offerSeriesMenu(
                    cardContext,
                    session,
                    one,
                    isAdmin: widget.account.isAdmin,
                    onChanged: _reload,
                    downloads: widget.downloads,
                  ),
                  action: continueSeries(
                    this.context,
                    session: session,
                    seriesId: one.id,
                    account: widget.account,
                    downloads: widget.downloads,
                    audiobooks: widget.audiobooks,
                    onClosed: _reload,
                  ),
                ),
              );
            },
          ),
        ),
        series,
      ),
    );
  }
}
