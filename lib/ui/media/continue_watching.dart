import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/media/media_about.dart';
import 'package:bookserver/ui/media/media_image.dart';
import 'package:bookserver/ui/media/media_item_card.dart';
import 'package:bookserver/ui/media/media_place.dart';
import 'package:bookserver/ui/media/media_play.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// A media server's Continue watching on Home: a heading over a row of wide cards — a movie's
/// backdrop, an episode's still — each with how far the user is; a tap plays one at its place. It
/// loads as it shows and again each time the server's [libraries] load, as they do when Home comes
/// back on top; with nothing in it, or when it fails, it shows nothing.
class ContinueWatching extends StatefulWidget {
  const ContinueWatching({
    super.key,
    required this.place,
    required this.libraries,
  });

  final MediaPlace place;
  final MediaLibraries libraries;

  @override
  State<ContinueWatching> createState() => _ContinueWatchingState();
}

class _ContinueWatchingState extends State<ContinueWatching> {
  List<MediaItem>? _items;
  var _opening = false;

  /// Counts the loads asked for: an answer to any but the last one is out of date.
  var _loads = 0;

  @override
  void initState() {
    super.initState();
    // While the libraries load, their end loads it.
    if (!widget.libraries.loading) {
      _load();
    }
  }

  @override
  void didUpdateWidget(ContinueWatching oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.libraries, widget.libraries) &&
        !widget.libraries.loading) {
      _load();
    }
  }

  Future<void> _load() async {
    final load = ++_loads;
    final place = widget.place;
    List<MediaItem>? items;
    try {
      items = await place.mediaServers.ask(
        place.record.id,
        (server) => server.continueWatching(),
      );
    } on Exception {
      // Left out: the libraries under it say why the server fails.
      items = null;
    }
    if (mounted && load == _loads) {
      setState(() => _items = items);
    }
  }

  Future<void> _play(MediaItem item) async {
    if (_opening) {
      return;
    }
    _opening = true;
    try {
      // Without onClosed: Home loads its libraries again as it comes back on top, and this row
      // with them.
      await playFromList(context, widget.place, item);
    } finally {
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    if (items == null || items.isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: Spacing.small),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.small,
        children: [
          Semantics(
            header: true,
            child: Text(
              context.t('media.continue_watching'),
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          SizedBox(
            height: coverCardHeight(
              context,
              width: Covers.continueWidth,
              aspectRatio: Covers.videoAspectRatio,
              withDetail: true,
            ),
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(width: Spacing.medium),
              itemBuilder: (context, index) => SizedBox(
                width: Covers.continueWidth,
                child: _card(context, items[index]),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _card(BuildContext context, MediaItem item) {
    final place = widget.place;
    final episode = item.kind == MediaItemKind.episode;
    return CoverCard(
      cover: MediaCover(
        mediaServers: place.mediaServers,
        recordId: place.record.id,
        path: episode ? item.image : item.backdrop ?? item.image,
        icon: mediaItemIcon(item.kind),
        aspectRatio: Covers.videoAspectRatio,
      ),
      name: episode ? item.showTitle ?? item.title : item.title,
      // A year is a name, not an amount: no digit grouping.
      detail: episode ? episodeName(context, item) : item.year?.toString(),
      progress: item.progress,
      finished: item.played,
      finishedLabel: context.t('media.watched'),
      onTap: () => _play(item),
    );
  }
}
