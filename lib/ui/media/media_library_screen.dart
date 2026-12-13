import 'dart:async';

import 'package:bookserver/data/account_controller.dart';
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
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/media/media_item_card.dart';
import 'package:bookserver/ui/media/media_item_screen.dart';
import 'package:bookserver/ui/media/media_menu.dart';
import 'package:bookserver/ui/media/media_place.dart';
import 'package:bookserver/ui/media/media_play.dart';
import 'package:bookserver/ui/preferences_scope.dart';
import 'package:bookserver/ui/sort_and_filter.dart';
import 'package:bookserver/ui/media/media_show_screen.dart';
import 'package:material_ui/material_ui.dart';

/// A media server's library: its movies or shows as posters, each with its year and how far the
/// user watched it — in the device's order, filtered by the sheet the top bar opens, with the A–Z
/// bar beside them while by name — and the libraries to switch to beside them. A movie opens its
/// details, a show its page; a long press offers marking either watched or unwatched.
class MediaLibraryScreen extends StatefulWidget {
  const MediaLibraryScreen({
    super.key,
    required this.session,
    required this.catalogs,
    required this.account,
    required this.downloads,
    required this.mediaServers,
    required this.record,
    required this.library,
    required this.libraries,
  });

  final SessionController session;
  final CatalogController catalogs;
  final AccountController account;
  final DownloadsController downloads;
  final MediaServersController mediaServers;

  /// The account's record of the server [library] is on.
  final MediaServerRecord record;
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

  MediaListing get _listing {
    final preferences = _preferences.preferences;
    return MediaListing(
      order: preferences.mediaOrder,
      descending: preferences.mediaDescending,
      watched: _watched,
      genre: _genre,
    );
  }

  /// Keeps [listing]'s order on the device and its filters on the screen, and loads the list
  /// again.
  void _list(MediaListing listing) {
    if (listing.order != _preferences.preferences.mediaOrder) {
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

  Future<void> _open(Widget screen) async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => screen));
    if (mounted) {
      _reloads.value++;
    }
  }

  MediaPlace get _place => MediaPlace(
    session: widget.session,
    catalogs: widget.catalogs,
    account: widget.account,
    downloads: widget.downloads,
    mediaServers: widget.mediaServers,
    record: widget.record,
    library: widget.library,
    libraries: widget.libraries,
  );

  void _openItem(MediaItem item) => _open(
    item.kind == MediaItemKind.show
        ? MediaShowScreen(place: _place, show: item)
        : MediaItemScreen(place: _place, item: item),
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
        SortAndFilterButton(filtered: filtered, onPressed: _showOptions),
        place.userMenu(),
      ],
      sidebar: place.sidebar(),
      builder: (context, items) => _withLetters(
        CoverGrid(
          controller: _grid,
          itemCount: items.length,
          withDetail: true,
          itemBuilder: (context, index) {
            final item = items[index];
            // The grid builds every card in its own context: the menu needs the card's.
            return Builder(
              builder: (cardContext) => MediaItemCard(
                mediaServers: mediaServers,
                recordId: record.id,
                item: item,
                // A year is a name, not an amount: no digit grouping.
                detail: item.year?.toString(),
                onTap: () => _openItem(item),
                onLongPress: () => offerMediaMenu(
                  cardContext,
                  mediaServers,
                  record.id,
                  item,
                  onChanged: () => _reloads.value++,
                ),
                action: mediaPlayAction(
                  this.context,
                  place,
                  item,
                  onClosed: () {
                    if (mounted) {
                      _reloads.value++;
                    }
                  },
                ),
              ),
            );
          },
        ),
        items,
      ),
    );
  }
}
