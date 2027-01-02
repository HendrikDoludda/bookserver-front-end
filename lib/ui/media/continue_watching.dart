import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/media/media_about.dart';
import 'package:bookserver/ui/media/media_image.dart';
import 'package:bookserver/ui/media/media_item_card.dart';
import 'package:bookserver/ui/media/media_place.dart';
import 'package:bookserver/ui/media/media_play.dart';
import 'package:bookserver/ui/media/media_row.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// A media server's Continue watching on Home: a row of wide cards — a movie's backdrop, an
/// episode's still — each with how far the user is; a tap plays one at its place.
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
  var _opening = false;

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
    final place = widget.place;
    return MediaRow<MediaItem>(
      titleKey: 'media.continue_watching',
      loadsWith: widget.libraries.loading ? null : widget.libraries,
      load: () => place.mediaServers.ask(
        place.record.id,
        (server) => server.continueWatching(),
      ),
      cardWidth: Covers.continueWidth,
      aspectRatio: Covers.videoAspectRatio,
      cardBuilder: _card,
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
