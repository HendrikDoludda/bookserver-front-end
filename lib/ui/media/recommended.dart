import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/video_api.dart';
import 'package:bookserver/ui/media/media_item_grid.dart';
import 'package:bookserver/ui/media/media_place.dart';
import 'package:bookserver/ui/media/media_row.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// The movies and shows the book server suggests to the user, on Home, by what they watched last and
/// scored well: posters that open, play and are marked as in their library. [onChanged] runs as
/// [mediaPageCard]'s does.
class Recommended extends StatelessWidget {
  const Recommended({
    super.key,
    required this.place,
    required this.libraries,
    required this.onChanged,
  });

  final MediaPlace place;

  /// The book server's own of movies and shows.
  final MediaLibraries libraries;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) => MediaRow<MediaItem>(
    titleKey: 'media.recommended',
    loadsWith: libraries.loading ? null : libraries,
    load: () => place.session.authorized(
      (api, token) => VideoApi(api).recommended(token),
    ),
    cardWidth: Covers.rowPosterWidth,
    aspectRatio: Covers.aspectRatio,
    cardBuilder: (_, item) =>
        mediaPageCard(context, place, item, onChanged: onChanged),
  );
}

/// The movies or shows like [item], at the end of its page, once its [details] are there; nothing
/// for an episode and for a server but the book server, which suggests none.
class SimilarTitles extends StatelessWidget {
  const SimilarTitles({
    super.key,
    required this.place,
    required this.item,
    required this.details,
    required this.padding,
    required this.onChanged,
  });

  final MediaPlace place;
  final MediaItem item;
  final MediaDetails? details;
  final EdgeInsets padding;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) =>
      place.record is! BookServerEntry || item.kind == MediaItemKind.episode
      ? const SizedBox.shrink()
      : MediaRow<MediaItem>(
          // Another item's row starts empty.
          key: ValueKey(item.id),
          titleKey: 'media.more_like_this',
          loadsWith: details,
          load: () => place.session.authorized(
            (api, token) => VideoApi(api).similar(token, item.id),
          ),
          cardWidth: Covers.rowPosterWidth,
          aspectRatio: Covers.aspectRatio,
          padding: padding,
          cardBuilder: (_, similar) =>
              mediaPageCard(context, place, similar, onChanged: onChanged),
        );
}
