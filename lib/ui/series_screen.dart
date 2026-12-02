import 'dart:async';

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/a_to_z_bar.dart';
import 'package:bookserver/ui/books_screen.dart';
import 'package:bookserver/ui/cover.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/library_sidebar.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/manage/edit_menu.dart';
import 'package:bookserver/ui/platform.dart';
import 'package:bookserver/ui/preferences_scope.dart';
import 'package:bookserver/ui/search_screen.dart';
import 'package:bookserver/ui/sort_and_filter.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:bookserver/ui/user_menu.dart';
import 'package:material_ui/material_ui.dart';

/// A library's series, in the order the device keeps and through the filters chosen while the
/// screen is open, with the [libraries] to switch to beside them, and the A–Z bar beside them while
/// they come by name. Each shows how many of its books the user has read; an admin's long press on
/// one offers to edit it.
class SeriesScreen extends StatefulWidget {
  const SeriesScreen({
    super.key,
    required this.session,
    required this.catalogs,
    required this.account,
    required this.library,
    required this.libraries,
  });

  final SessionController session;
  final CatalogController catalogs;
  final AccountController account;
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

  /// [grid], with the A–Z bar beside it while the [series] come by name and each has its letter:
  /// on the hand's side on a phone or tablet, on the right on a desktop.
  Widget _withLetters(Widget grid, List<Series> series) {
    final preferences = _preferences.preferences;
    if (preferences.seriesOrder != SeriesOrder.name ||
        series.any((one) => one.initial == null)) {
      return grid;
    }
    final onLeft =
        isPhoneOrTablet() && preferences.handedness == Handedness.left;
    final bar = SafeArea(
      left: onLeft,
      right: !onLeft,
      top: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Spacing.small),
        child: AToZBar(
          firstIndex: _firstIndexIn(series),
          onJump: _grid.jumpToIndex,
        ),
      ),
    );
    return Row(
      textDirection: TextDirection.ltr,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: onLeft
          ? [bar, Expanded(child: grid)]
          : [Expanded(child: grid), bar],
    );
  }

  void _order(SeriesOrder order) {
    unawaited(_preferences.setSeriesOrder(order));
    _reloads.value++;
  }

  void _filter(SeriesFilters filters) {
    setState(() => _filters = filters);
    _reloads.value++;
  }

  void _showOptions() => showSeriesOptions(
    context,
    session: widget.session,
    libraryId: widget.library.id,
    order: _preferences.preferences.seriesOrder,
    filters: _filters,
    onOrder: _order,
    onFilters: _filter,
  );

  Future<void> _open(Series series) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BooksScreen(
          session: widget.session,
          catalogs: widget.catalogs,
          account: widget.account,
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

  /// Offers an admin to edit [series] over the card [cardContext] built, and loads the series again
  /// once its form saved.
  Future<void> _offerEdit(BuildContext cardContext, Series series) async {
    if (await offerSeriesEdit(cardContext, widget.session, series) && mounted) {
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
      load: () => session.authorized(
        (api, sessionToken) => BrowseApi(api).seriesOf(
          widget.library.id,
          sessionToken,
          order: _preferences.preferences.seriesOrder,
          filters: _filters,
        ),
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
                libraries: widget.libraries,
              ),
            ),
          ),
        ),
        SortAndFilterButton(filtered: filtered, onPressed: _showOptions),
        UserMenu(
          session: session,
          catalogs: widget.catalogs,
          account: widget.account,
        ),
      ],
      sidebar: LibrarySidebar(
        session: session,
        catalogs: widget.catalogs,
        account: widget.account,
        libraries: widget.libraries,
        current: widget.library,
      ),
      // An admin's menu shows once the account says so.
      builder: (context, series) => ListenableBuilder(
        listenable: widget.account,
        builder: (context, _) => _withLetters(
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
                  onTap: () => _open(one),
                  onLongPress: widget.account.isAdmin
                      ? () => _offerEdit(cardContext, one)
                      : null,
                ),
              );
            },
          ),
          series,
        ),
      ),
    );
  }
}
