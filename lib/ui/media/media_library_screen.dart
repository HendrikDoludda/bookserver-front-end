import 'dart:async';

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/a_to_z_bar.dart';
import 'package:bookserver/ui/count_line.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/filter_bar.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/media/media_collections_screen.dart';
import 'package:bookserver/ui/media/media_item_grid.dart';
import 'package:bookserver/ui/media/media_names.dart';
import 'package:bookserver/ui/media/media_place.dart';
import 'package:bookserver/ui/preferences_scope.dart';
import 'package:material_ui/material_ui.dart';

/// A media server's library: how many movies or shows it lists, then each as a poster with its
/// year and how far the user watched it — in the device's order, filtered by the bar above them,
/// with the A–Z bar beside them while by name — and the libraries to switch to beside them.
/// A movie opens its details, a show its page; a long press offers marking either watched or
/// unwatched. While the library has collections, the top bar opens them.
class MediaLibraryScreen extends StatefulWidget {
  const MediaLibraryScreen({
    super.key,
    required this.session,
    required this.catalogs,
    required this.account,
    required this.downloads,
    required this.audiobooks,
    required this.mediaServers,
    required this.record,
    required this.library,
    required this.libraries,
  });

  final SessionController session;
  final CatalogController catalogs;
  final AccountController account;
  final DownloadsController downloads;
  final AudiobookPlayer audiobooks;
  final MediaServersController mediaServers;

  /// The account's record of the server [library] is on.
  final MediaServerEntry record;
  final MediaLibrary library;

  /// The book server's libraries, as the library grid loaded them, for the sidebar.
  final List<Library> libraries;

  @override
  State<MediaLibraryScreen> createState() => _MediaLibraryScreenState();
}

class _MediaLibraryScreenState extends State<MediaLibraryScreen> {
  /// Loads the items again, keeping them on screen: a screen opened from here closed, and what the
  /// user watched there shows, or another order or filter was chosen.
  final _reloads = ValueNotifier(0);

  late PreferencesController _preferences;

  /// The filters, held while the screen is open; the order is the device's.
  var _filters = const MediaListing();

  late final _choices = FilterValues<MediaFilterValues>(
    () => widget.mediaServers.ask(
      widget.record.id,
      (server) => server.filterValues(widget.library),
    ),
  );

  /// Jumps to an item from the A–Z bar.
  final _grid = CoverGridController();

  /// The list the A–Z bar's letters were last found in, and each letter's first item in it.
  List<MediaItem>? _lettered;
  var _firstIndex = const <String, int>{};

  /// Whether the library has collections, which the top bar then opens; false until they load,
  /// and when they don't.
  var _hasCollections = false;

  @override
  void initState() {
    super.initState();
    unawaited(_findCollections());
  }

  Future<void> _findCollections() async {
    try {
      final collections = await widget.mediaServers.ask(
        widget.record.id,
        (server) => server.collections(widget.library),
      );
      if (mounted) {
        setState(() => _hasCollections = collections.isNotEmpty);
      }
    } on Exception {
      // The library lists its items without them; only the Collections button stays away.
    }
  }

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

  bool get _hasRatings =>
      widget.mediaServers.serverWith(widget.record.id)?.hasRatings ?? true;

  bool get _hasScores =>
      widget.mediaServers.serverWith(widget.record.id)?.hasScores ?? false;

  MediaListing get _listing {
    final preferences = _preferences.preferences;
    return _filters.copyWith(
      order: preferences.mediaOrder.forKind(
        widget.library.kind,
        hasRatings: _hasRatings,
        hasScores: _hasScores,
      ),
      descending: preferences.mediaDescending,
    );
  }

  /// Keeps [listing]'s order on the device and its filters on the screen, and loads the list
  /// again.
  void _list(MediaListing listing) {
    // Against the order this library lists by, so a movie library's filter leaves a show-only
    // choice stored for the show libraries.
    if (listing.order != _listing.order) {
      unawaited(_preferences.setMediaOrder(listing.order));
    }
    if (listing.descending != _preferences.preferences.mediaDescending) {
      unawaited(_preferences.setMediaDescending(listing.descending));
    }
    setState(() => _filters = listing);
    _reloads.value++;
  }

  Widget _filterBar(BuildContext context) {
    final listing = _listing;
    final choices = _choices.values;
    return FilterBar(
      onClear: listing.filtered ? _clear : null,
      children: [
        OrderChoice<MediaOrder>(
          values: MediaOrder.offeredFor(
            widget.library.kind,
            hasRatings: _hasRatings,
            hasScores: _hasScores,
          ),
          labelOf: (order) => context.t(switch (order) {
            MediaOrder.name => 'browse.sort_name',
            MediaOrder.year => 'browse.sort_year',
            MediaOrder.added => 'browse.sort_added',
            MediaOrder.rating => 'media.sort_rating',
            MediaOrder.myScore => 'browse.sort_my_score',
            MediaOrder.latestEpisode => 'media.sort_latest_episode',
          }),
          order: listing.order,
          direction: listing.descending
              ? SortDirection.descending
              : SortDirection.ascending,
          onOrder: (order) => _list(
            listing.copyWith(order: order, descending: order.startsDescending),
          ),
          onDirection: (direction) => _list(
            listing.copyWith(descending: direction == SortDirection.descending),
          ),
        ),
        FilterChoice<WatchedFilter>(
          name: context.t('browse.progress'),
          values: const [WatchedFilter.unwatched, WatchedFilter.watched],
          labelOf: (watched) => context.t(switch (watched) {
            WatchedFilter.all => 'browse.show_all',
            WatchedFilter.unwatched => 'media.show_unwatched',
            WatchedFilter.watched => 'media.show_watched',
          }),
          chosen: listing.watched == WatchedFilter.all ? null : listing.watched,
          onChosen: (watched) =>
              _list(listing.copyWith(watched: watched ?? WatchedFilter.all)),
        ),
        FilterChoice<MediaGenre>(
          name: context.t('media.genre'),
          values: choices?.genres ?? const [],
          labelOf: (genre) => genre.name,
          chosen: listing.genre,
          onChosen: (genre) => _list(listing.copyWith(genre: () => genre)),
        ),
        FilterChoice<int>(
          name: context.t('browse.decade'),
          values: choices?.decades ?? const [],
          labelOf: (decade) => decadeName(context, decade),
          chosen: listing.decade,
          onChosen: (decade) => _list(listing.copyWith(decade: () => decade)),
        ),
        FilterChoice<MediaResolution>(
          name: context.t('media.resolution'),
          values: choices?.resolutions ?? const [],
          labelOf: (resolution) => switch (resolution) {
            MediaResolution.uhd => '4K',
            MediaResolution.qhd => '1440p',
            MediaResolution.fullHd => '1080p',
            MediaResolution.hd => '720p',
            MediaResolution.lower => context.t('media.resolution_lower'),
          },
          chosen: listing.resolution,
          onChosen: (resolution) =>
              _list(listing.copyWith(resolution: () => resolution)),
        ),
        FilterChoice<bool>(
          name: context.t('media.hdr'),
          values: choices?.hdr ?? false ? const [true, false] : const [],
          labelOf: (hdr) =>
              context.t(hdr ? 'media.hdr_with' : 'media.hdr_without'),
          chosen: listing.hdr,
          onChosen: (hdr) => _list(listing.copyWith(hdr: () => hdr)),
        ),
        FilterChoice<String>(
          name: context.t('media.audio_language'),
          values: [...?choices?.audioLanguages]
            ..sort((a, b) => languageName(a).compareTo(languageName(b))),
          labelOf: languageName,
          chosen: listing.audioLanguage,
          onChosen: (language) =>
              _list(listing.copyWith(audioLanguage: () => language)),
        ),
      ],
    );
  }

  void _clear() => _list(
    MediaListing(order: _listing.order, descending: _listing.descending),
  );

  /// [grid], with the A–Z bar beside it while the [items] come by name, either way: each under the
  /// letter of the title its server sorts it by.
  Widget _withLetters(Widget grid, List<MediaItem> items) {
    final preferences = _preferences.preferences;
    if (preferences.mediaOrder != MediaOrder.name) {
      return grid;
    }
    if (!identical(items, _lettered)) {
      _lettered = items;
      _firstIndex = firstIndexOf(
        items.map((item) => item.sortTitle ?? item.title),
      );
    }
    return BesideLetters(
      grid: grid,
      handedness: preferences.handedness,
      bar: AToZBar(
        firstIndex: _firstIndex,
        onJump: _grid.jumpToIndex,
        reversed: preferences.mediaDescending,
      ),
    );
  }

  /// Loads the items again once a page, the player or a menu opened from here is done with them.
  void _changed() {
    if (mounted) {
      _reloads.value++;
      // An admin may have made the first one, or deleted the last.
      if (widget.record is BookServerEntry) {
        unawaited(_findCollections());
      }
    }
  }

  Future<void> _openCollections() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            MediaCollectionsScreen(place: _place, library: widget.library),
      ),
    );
    _changed();
  }

  MediaPlace get _place => MediaPlace(
    session: widget.session,
    catalogs: widget.catalogs,
    account: widget.account,
    downloads: widget.downloads,
    audiobooks: widget.audiobooks,
    mediaServers: widget.mediaServers,
    record: widget.record,
    library: widget.library,
    libraries: widget.libraries,
  );

  @override
  Widget build(BuildContext context) {
    final mediaServers = widget.mediaServers;
    final record = widget.record;
    final place = _place;
    final filtered = _listing.filtered;
    return ListScreen<MediaItem>(
      title: widget.library.name,
      emptyKey: filtered ? 'media.library_none_match' : 'media.library_empty',
      emptyAction: filtered
          ? TextButton(
              onPressed: _clear,
              child: Text(context.t('browse.clear_filters')),
            )
          : null,
      reloadKey: 'home.reload',
      reloadOn: _reloads,
      // Reads the listing when it runs: a change reloads before this screen builds again.
      load: () {
        final listing = _listing;
        _choices.listLoads(listing);
        return mediaServers.ask(
          record.id,
          (server) => server.items(widget.library, listing: listing),
        );
      },
      above: ListenableBuilder(
        listenable: _choices,
        builder: (context, _) => _filterBar(context),
      ),
      actions: [
        if (_hasCollections)
          IconButton(
            icon: const Icon(Icons.collections_bookmark),
            tooltip: context.t('media.collections'),
            onPressed: _openCollections,
          ),
        place.userMenu(),
      ],
      sidebar: place.sidebar(),
      builder: (context, items) => _withLetters(
        withCountLine(
          context.plural(switch (widget.library.kind) {
            MediaLibraryKind.movies => 'media.movie_count',
            MediaLibraryKind.shows => 'media.show_count',
          }, items.length),
          MediaItemGrid(
            controller: _grid,
            place: place,
            items: items,
            onChanged: _changed,
          ),
        ),
        items,
      ),
    );
  }
}
