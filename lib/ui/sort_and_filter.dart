import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/library_type.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/books_screen.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// The top bar's button that opens a list's sort and filter sheet, with a dot on it while a
/// filter is on.
class SortAndFilterButton extends StatelessWidget {
  const SortAndFilterButton({
    super.key,
    required this.filtered,
    required this.onPressed,
  });

  /// Whether a filter is on.
  final bool filtered;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    icon: Badge(isLabelVisible: filtered, child: const Icon(Icons.tune)),
    tooltip: context.t('browse.sort_and_filter'),
    onPressed: onPressed,
  );
}

/// Shows the sort and filter sheet of library [libraryId]'s series: their [order], its
/// [direction] and the [filters] at once, the library's tags and authors to filter by once they
/// have loaded. The order by number of books is named for the library's [libraryType]. Each
/// choice goes to [onOrder], [onDirection] or [onFilters] as it is made; a new order runs the way
/// it starts.
Future<void> showSeriesOptions(
  BuildContext context, {
  required SessionController session,
  required int libraryId,
  required LibraryType libraryType,
  required SeriesOrder order,
  required SortDirection direction,
  required SeriesFilters filters,
  required ValueChanged<SeriesOrder> onOrder,
  required ValueChanged<SortDirection> onDirection,
  required ValueChanged<SeriesFilters> onFilters,
}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  builder: (_) => _SeriesOptions(
    session: session,
    libraryId: libraryId,
    libraryType: libraryType,
    order: order,
    direction: direction,
    filters: filters,
    onOrder: onOrder,
    onDirection: onDirection,
    onFilters: onFilters,
  ),
);

/// Shows the sort and filter sheet of a series' books: their [order], its [direction] and which of
/// them [read] shows. Each choice goes to [onOrder], [onDirection] or [onRead] as it is made; a new
/// order runs the way it starts.
Future<void> showBookOptions(
  BuildContext context, {
  required BookOrder order,
  required SortDirection direction,
  required ReadFilter read,
  required ValueChanged<BookOrder> onOrder,
  required ValueChanged<SortDirection> onDirection,
  required ValueChanged<ReadFilter> onRead,
}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  builder: (_) => _BookOptions(
    order: order,
    direction: direction,
    read: read,
    onOrder: onOrder,
    onDirection: onDirection,
    onRead: onRead,
  ),
);

/// Shows the sort and filter sheet of a media library's movies or shows: the orders a library of
/// [kind] offers — the rating only where the server [hasRatings], the user's own score only where
/// it [hasScores] — [listing]'s order, its direction and its filters at once, the library's genres
/// to keep to once [loadGenres] has them. Each choice goes to [onListing] as it is made; a new
/// order runs the way it starts.
Future<void> showMediaOptions(
  BuildContext context, {
  required MediaLibraryKind kind,
  required bool hasRatings,
  required bool hasScores,
  required MediaListing listing,
  required Future<List<MediaGenre>> Function() loadGenres,
  required ValueChanged<MediaListing> onListing,
}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  builder: (_) => _MediaOptions(
    kind: kind,
    hasRatings: hasRatings,
    hasScores: hasScores,
    listing: listing,
    loadGenres: loadGenres,
    onListing: onListing,
  ),
);

/// Shows a sheet of a list's orders alone, [values] each named by [labelOf]: [order] chosen,
/// running [direction]'s way. Each choice goes to [onOrder] or [onDirection] as it is made; a new
/// order runs the way [startOf] says it starts.
Future<void> showOrderOptions<T>(
  BuildContext context, {
  required List<T> values,
  required String Function(T order) labelOf,
  required SortDirection Function(T order) startOf,
  required T order,
  required SortDirection direction,
  required ValueChanged<T> onOrder,
  required ValueChanged<SortDirection> onDirection,
}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  builder: (_) => _OrderOptions<T>(
    values: values,
    labelOf: labelOf,
    startOf: startOf,
    order: order,
    direction: direction,
    onOrder: onOrder,
    onDirection: onDirection,
  ),
);

class _OrderOptions<T> extends StatefulWidget {
  const _OrderOptions({
    required this.values,
    required this.labelOf,
    required this.startOf,
    required this.order,
    required this.direction,
    required this.onOrder,
    required this.onDirection,
  });

  final List<T> values;
  final String Function(T order) labelOf;
  final SortDirection Function(T order) startOf;
  final T order;
  final SortDirection direction;
  final ValueChanged<T> onOrder;
  final ValueChanged<SortDirection> onDirection;

  @override
  State<_OrderOptions<T>> createState() => _OrderOptionsState<T>();
}

class _OrderOptionsState<T> extends State<_OrderOptions<T>> {
  late var _order = widget.order;
  late var _direction = widget.direction;

  @override
  Widget build(BuildContext context) => _Sheet(
    children: [
      _Ordering(
        orders: _Choices<T>(
          titleKey: 'browse.sort_by',
          values: widget.values,
          labelOf: widget.labelOf,
          chosen: _order,
          onChosen: (order) {
            if (order != null) {
              setState(() {
                _order = order;
                _direction = widget.startOf(order);
              });
              widget.onOrder(order);
            }
          },
        ),
        direction: _direction,
        onDirection: (direction) {
          setState(() => _direction = direction);
          widget.onDirection(direction);
        },
      ),
    ],
  );
}

class _SeriesOptions extends StatefulWidget {
  const _SeriesOptions({
    required this.session,
    required this.libraryId,
    required this.libraryType,
    required this.order,
    required this.direction,
    required this.filters,
    required this.onOrder,
    required this.onDirection,
    required this.onFilters,
  });

  final SessionController session;
  final int libraryId;
  final LibraryType libraryType;
  final SeriesOrder order;
  final SortDirection direction;
  final SeriesFilters filters;
  final ValueChanged<SeriesOrder> onOrder;
  final ValueChanged<SortDirection> onDirection;
  final ValueChanged<SeriesFilters> onFilters;

  @override
  State<_SeriesOptions> createState() => _SeriesOptionsState();
}

class _SeriesOptionsState extends State<_SeriesOptions> {
  late var _order = widget.order;
  late var _direction = widget.direction;
  late var _filters = widget.filters;

  /// The library's tags and authors; null while they load.
  ({List<String> tags, List<String> authors})? _choices;
  var _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _reload() {
    setState(() => _failed = false);
    _load();
  }

  Future<void> _load() async {
    try {
      final choices = await widget.session.authorized((api, token) async {
        final browse = BrowseApi(api);
        return (
          tags: await browse.libraryTags(widget.libraryId, token),
          authors: await browse.libraryAuthors(widget.libraryId, token),
        );
      });
      if (mounted) {
        setState(() => _choices = choices);
      }
    } on Exception {
      if (mounted) {
        setState(() => _failed = true);
      }
    }
  }

  void _chooseOrder(SeriesOrder order) {
    setState(() {
      _order = order;
      _direction = order.start;
    });
    widget.onOrder(order);
  }

  void _chooseDirection(SortDirection direction) {
    setState(() => _direction = direction);
    widget.onDirection(direction);
  }

  void _filter(SeriesFilters filters) {
    setState(() => _filters = filters);
    widget.onFilters(filters);
  }

  @override
  Widget build(BuildContext context) {
    final choices = _choices;
    return _Sheet(
      children: [
        _Ordering(
          orders: _Choices<SeriesOrder>(
            titleKey: 'browse.sort_by',
            values: SeriesOrder.values,
            labelOf: (order) => context.t(switch (order) {
              SeriesOrder.name => 'browse.sort_name',
              SeriesOrder.added => 'browse.sort_added',
              SeriesOrder.year => 'browse.sort_year',
              SeriesOrder.books => booksHeadingKey(widget.libraryType),
              SeriesOrder.score => 'browse.sort_score',
              SeriesOrder.myScore => 'browse.sort_my_score',
              SeriesOrder.modified => 'browse.sort_modified',
            }),
            chosen: _order,
            onChosen: (order) {
              if (order != null) {
                _chooseOrder(order);
              }
            },
          ),
          direction: _direction,
          onDirection: _chooseDirection,
        ),
        _ReadChoices(
          chosen: _filters.read,
          onChosen: (read) => _filter(_filters.withRead(read)),
        ),
        if (_failed)
          _NotLoaded(onReload: _reload)
        else if (choices == null)
          const LinearProgressIndicator()
        else ...[
          if (choices.tags.isNotEmpty)
            _Choices<String>(
              titleKey: 'browse.tag',
              values: choices.tags,
              labelOf: (tag) => tag,
              chosen: _filters.tag,
              canUnselect: true,
              onChosen: (tag) => _filter(_filters.withTag(tag)),
            ),
          if (choices.authors.isNotEmpty)
            _Choices<String>(
              titleKey: 'browse.author',
              values: choices.authors,
              labelOf: (author) => author,
              chosen: _filters.author,
              canUnselect: true,
              onChosen: (author) => _filter(_filters.withAuthor(author)),
            ),
        ],
        _ClearFilters(
          onPressed: _filters.any ? () => _filter(SeriesFilters.none) : null,
        ),
      ],
    );
  }
}

class _BookOptions extends StatefulWidget {
  const _BookOptions({
    required this.order,
    required this.direction,
    required this.read,
    required this.onOrder,
    required this.onDirection,
    required this.onRead,
  });

  final BookOrder order;
  final SortDirection direction;
  final ReadFilter read;
  final ValueChanged<BookOrder> onOrder;
  final ValueChanged<SortDirection> onDirection;
  final ValueChanged<ReadFilter> onRead;

  @override
  State<_BookOptions> createState() => _BookOptionsState();
}

class _BookOptionsState extends State<_BookOptions> {
  late var _order = widget.order;
  late var _direction = widget.direction;
  late var _read = widget.read;

  void _chooseOrder(BookOrder order) {
    setState(() {
      _order = order;
      _direction = order.start;
    });
    widget.onOrder(order);
  }

  void _chooseDirection(SortDirection direction) {
    setState(() => _direction = direction);
    widget.onDirection(direction);
  }

  void _chooseRead(ReadFilter read) {
    setState(() => _read = read);
    widget.onRead(read);
  }

  @override
  Widget build(BuildContext context) {
    return _Sheet(
      children: [
        _Ordering(
          orders: _Choices<BookOrder>(
            titleKey: 'browse.sort_by',
            values: BookOrder.values,
            labelOf: (order) => context.t(switch (order) {
              BookOrder.readingOrder => 'browse.sort_reading_order',
              BookOrder.title => 'browse.sort_title',
              BookOrder.added => 'browse.sort_added',
              BookOrder.modified => 'browse.sort_modified',
            }),
            chosen: _order,
            onChosen: (order) {
              if (order != null) {
                _chooseOrder(order);
              }
            },
          ),
          direction: _direction,
          onDirection: _chooseDirection,
        ),
        _ReadChoices(chosen: _read, onChosen: _chooseRead),
        _ClearFilters(
          onPressed: _read != ReadFilter.all
              ? () => _chooseRead(ReadFilter.all)
              : null,
        ),
      ],
    );
  }
}

class _MediaOptions extends StatefulWidget {
  const _MediaOptions({
    required this.kind,
    required this.hasRatings,
    required this.hasScores,
    required this.listing,
    required this.loadGenres,
    required this.onListing,
  });

  final MediaLibraryKind kind;
  final bool hasRatings;
  final bool hasScores;
  final MediaListing listing;
  final Future<List<MediaGenre>> Function() loadGenres;
  final ValueChanged<MediaListing> onListing;

  @override
  State<_MediaOptions> createState() => _MediaOptionsState();
}

class _MediaOptionsState extends State<_MediaOptions> {
  late var _listing = widget.listing;

  /// The library's genres; null while they load.
  List<MediaGenre>? _genres;
  var _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _reload() {
    setState(() => _failed = false);
    _load();
  }

  Future<void> _load() async {
    try {
      final genres = await widget.loadGenres();
      if (mounted) {
        setState(() => _genres = genres);
      }
    } on Exception {
      if (mounted) {
        setState(() => _failed = true);
      }
    }
  }

  void _list({
    MediaOrder? order,
    bool? descending,
    WatchedFilter? watched,
    MediaGenre? genre,
    bool anyGenre = false,
  }) {
    final listing = MediaListing(
      order: order ?? _listing.order,
      descending: descending ?? order?.startsDescending ?? _listing.descending,
      watched: watched ?? _listing.watched,
      genre: anyGenre ? genre : _listing.genre,
    );
    setState(() => _listing = listing);
    widget.onListing(listing);
  }

  @override
  Widget build(BuildContext context) {
    final genres = _genres;
    return _Sheet(
      children: [
        _Ordering(
          orders: _Choices<MediaOrder>(
            titleKey: 'browse.sort_by',
            values: MediaOrder.offeredFor(
              widget.kind,
              hasRatings: widget.hasRatings,
              hasScores: widget.hasScores,
            ),
            labelOf: (order) => context.t(switch (order) {
              MediaOrder.name => 'browse.sort_name',
              MediaOrder.year => 'browse.sort_year',
              MediaOrder.added => 'browse.sort_added',
              MediaOrder.rating => 'media.sort_rating',
              MediaOrder.myScore => 'browse.sort_my_score',
              MediaOrder.latestEpisode => 'media.sort_latest_episode',
            }),
            chosen: _listing.order,
            onChosen: (order) {
              if (order != null) {
                _list(order: order);
              }
            },
          ),
          direction: _listing.descending
              ? SortDirection.descending
              : SortDirection.ascending,
          onDirection: (direction) =>
              _list(descending: direction == SortDirection.descending),
        ),
        _Choices<WatchedFilter>(
          titleKey: 'browse.show',
          values: WatchedFilter.values,
          labelOf: (watched) => context.t(switch (watched) {
            WatchedFilter.all => 'browse.show_all',
            WatchedFilter.unwatched => 'media.show_unwatched',
            WatchedFilter.watched => 'media.show_watched',
          }),
          chosen: _listing.watched,
          onChosen: (watched) {
            if (watched != null) {
              _list(watched: watched);
            }
          },
        ),
        if (_failed)
          _NotLoaded(textKey: 'media.genres_not_loaded', onReload: _reload)
        else if (genres == null)
          const LinearProgressIndicator()
        else if (genres.isNotEmpty)
          _Choices<MediaGenre>(
            titleKey: 'media.genre',
            values: genres,
            labelOf: (genre) => genre.name,
            chosen: _listing.genre,
            canUnselect: true,
            onChosen: (genre) => _list(genre: genre, anyGenre: true),
          ),
        _ClearFilters(
          onPressed: _listing.filtered
              ? () => _list(watched: WatchedFilter.all, anyGenre: true)
              : null,
        ),
      ],
    );
  }
}

/// The [orders] to choose from, with the way the chosen one runs under them.
class _Ordering extends StatelessWidget {
  const _Ordering({
    required this.orders,
    required this.direction,
    required this.onDirection,
  });

  final Widget orders;
  final SortDirection direction;
  final ValueChanged<SortDirection> onDirection;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: Spacing.small,
    children: [
      orders,
      SegmentedButton<SortDirection>(
        segments: [
          ButtonSegment(
            value: SortDirection.ascending,
            icon: const Icon(Icons.arrow_upward),
            label: Text(context.t('browse.sort_ascending')),
          ),
          ButtonSegment(
            value: SortDirection.descending,
            icon: const Icon(Icons.arrow_downward),
            label: Text(context.t('browse.sort_descending')),
          ),
        ],
        selected: {direction},
        showSelectedIcon: false,
        onSelectionChanged: (chosen) => onDirection(chosen.single),
      ),
    ],
  );
}

/// A sheet's sections, one under the other, scrolling when they don't fit.
class _Sheet extends StatelessWidget {
  const _Sheet({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        Spacing.large,
        0,
        Spacing.large,
        Spacing.medium,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.large,
        children: children,
      ),
    ),
  );
}

/// The choice between all of a list, only what the user hasn't finished, and only what they have.
class _ReadChoices extends StatelessWidget {
  const _ReadChoices({required this.chosen, required this.onChosen});

  final ReadFilter chosen;
  final ValueChanged<ReadFilter> onChosen;

  @override
  Widget build(BuildContext context) => _Choices<ReadFilter>(
    titleKey: 'browse.show',
    values: ReadFilter.values,
    labelOf: (read) => context.t(switch (read) {
      ReadFilter.all => 'browse.show_all',
      ReadFilter.unfinished => 'browse.show_unfinished',
      ReadFilter.finished => 'browse.show_finished',
    }),
    chosen: chosen,
    onChosen: (read) {
      if (read != null) {
        onChosen(read);
      }
    },
  );
}

/// One of [values] chosen under a title, as chips; choosing the [chosen] one again unselects it,
/// which chooses null, when [canUnselect].
class _Choices<T> extends StatelessWidget {
  const _Choices({
    required this.titleKey,
    required this.values,
    required this.labelOf,
    required this.chosen,
    required this.onChosen,
    this.canUnselect = false,
  });

  final String titleKey;
  final List<T> values;
  final String Function(T value) labelOf;
  final T? chosen;
  final ValueChanged<T?> onChosen;
  final bool canUnselect;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: Spacing.small,
    children: [
      Text(context.t(titleKey), style: Theme.of(context).textTheme.titleSmall),
      Wrap(
        spacing: Spacing.small,
        runSpacing: Spacing.small,
        children: [
          for (final value in values)
            ChoiceChip(
              label: Text(labelOf(value)),
              selected: value == chosen,
              onSelected: (selected) {
                if (selected) {
                  onChosen(value);
                } else if (canUnselect) {
                  onChosen(null);
                }
              },
            ),
        ],
      ),
    ],
  );
}

/// Why the choices to filter by aren't there — the tags and authors, unless [textKey] says
/// otherwise — with Reload under it.
class _NotLoaded extends StatelessWidget {
  const _NotLoaded({
    required this.onReload,
    this.textKey = 'browse.filters_not_loaded',
  });

  final VoidCallback onReload;
  final String textKey;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: Spacing.small,
    children: [
      Text(
        context.t(textKey),
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      ),
      TextButton(onPressed: onReload, child: Text(context.t('browse.reload'))),
    ],
  );
}

/// Takes every filter off; null [onPressed] while none is on.
class _ClearFilters extends StatelessWidget {
  const _ClearFilters({required this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: TextButton(
      onPressed: onPressed,
      child: Text(context.t('browse.clear_filters')),
    ),
  );
}
