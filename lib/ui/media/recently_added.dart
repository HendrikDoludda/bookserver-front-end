import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/video_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/media/media_item_grid.dart';
import 'package:bookserver/ui/media/media_place.dart';
import 'package:bookserver/ui/media/media_row.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// The movies and shows the book server got last, on Home: posters with a movie's year, or how many
/// episodes of a show are new, each opening, playing and marked as in its library. [onChanged]
/// runs as [mediaPageCard]'s does.
class RecentlyAdded extends StatelessWidget {
  const RecentlyAdded({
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
  Widget build(BuildContext context) => MediaRow<AddedTitle>(
    titleKey: 'media.recently_added',
    loadsWith: libraries.loading ? null : libraries,
    load: () => place.session.authorized(
      (api, token) => VideoApi(api).recentlyAdded(token),
    ),
    cardWidth: Covers.rowPosterWidth,
    aspectRatio: Covers.aspectRatio,
    cardBuilder: (_, added) => mediaPageCard(
      context,
      place,
      added.item,
      onChanged: onChanged,
      detail: switch (added.newEpisodes) {
        final count? => context.plural('media.new_episode_count', count),
        null => null,
      },
    ),
  );
}
