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
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/media/media_collections_screen.dart';
import 'package:bookserver/ui/media/media_item_grid.dart';
import 'package:bookserver/ui/media/media_place.dart';
import 'package:bookserver/ui/preferences_scope.dart';
import 'package:bookserver/ui/sort_and_filter.dart';
import 'package:material_ui/material_ui.dart';

/// A media server's library: how many movies or shows it lists, then each as a poster with its
/// year and how far the user watched it — in the device's order, filtered by the sheet the top bar
/// opens, with the A–Z bar beside them while by name — and the libraries to switch to beside them.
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
  var _watched = WatchedFilter.all;
  MediaGenre? _genre;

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
    _grid.dispose();
    super.dispose();
  }

  bool get _hasRatings =>
      widget.mediaServers.serverWith(widget.record.id)?.hasRatings ?? true;

  bool get _hasScores =>
      widget.mediaServers.serverWith(widget.record.id)?.hasScores ?? false;

  MediaListing get _listing {
    final preferences = _preferences.preferences;
    return MediaListing(
      order: preferences.mediaOrder.forKind(
        widget.library.kind,
        hasRatings: _hasRatings,
        hasScores: _hasScores,
      ),
      descending: preferences.mediaDescending,
      watched: _watched,
      genre: _genre,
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
    setState(() {
      _watched = listing.watched;
      _genre = listing.genre;
    });
    _reloads.value++;
  }

  void _showOptions() => showMediaOptions(
    context,
    kind: widget.library.kind,
    hasRatings: _hasRatings,
    hasScores: _hasScores,
    listing: _listing,
    loadGenres: () => widget.mediaServers.ask(
      widget.record.id,
      (server) => server.genres(widget.library),
    ),
    onListing: _list,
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
              onPressed: () => _list(
                MediaListing(
                  order: _listing.order,
                  descending: _listing.descending,
                ),
              ),
              child: Text(context.t('browse.clear_filters')),
            )
          : null,
      reloadKey: 'home.reload',
      reloadOn: _reloads,
      // Reads the listing when it runs: a change reloads before this screen builds again.
      load: () => mediaServers.ask(
        record.id,
        (server) => server.items(widget.library, listing: _listing),
      ),
      actions: [
        if (_hasCollections)
          IconButton(
            icon: const Icon(Icons.collections_bookmark),
            tooltip: context.t('media.collections'),
            onPressed: _openCollections,
          ),
        SortAndFilterButton(filtered: filtered, onPressed: _showOptions),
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
