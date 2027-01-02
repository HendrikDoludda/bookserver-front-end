import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/media/media_about.dart';
import 'package:bookserver/ui/media/media_item_card.dart';
import 'package:bookserver/ui/media/media_item_screen.dart';
import 'package:bookserver/ui/media/media_menu.dart';
import 'package:bookserver/ui/media/media_place.dart';
import 'package:bookserver/ui/media/media_play.dart';
import 'package:bookserver/ui/media/media_show_screen.dart';
import 'package:material_ui/material_ui.dart';

/// [items] — a media library's or a collection's movies and shows — as posters, each with its year
/// and how far the user watched it, and its Play button. A movie opens its details, a show its
/// page; a long press offers marking either watched or unwatched. [onChanged] runs once a page
/// opened from here or the player closes, and once a mark is set: what the user watched there
/// shows when the list loads again.
class MediaItemGrid extends StatelessWidget {
  const MediaItemGrid({
    super.key,
    required this.place,
    required this.items,
    required this.onChanged,
    this.controller,
  });

  final MediaPlace place;
  final List<MediaItem> items;
  final VoidCallback onChanged;

  /// Jumps to an item, as the A–Z bar asks.
  final CoverGridController? controller;

  @override
  Widget build(BuildContext context) => CoverGrid(
    controller: controller,
    itemCount: items.length,
    withDetail: true,
    itemBuilder: (_, index) =>
        mediaPageCard(context, place, items[index], onChanged: onChanged),
  );
}

/// The card of a movie, a show or an episode on the page [pageContext] is of: a tap opens the
/// item's own page, a long press offers marking it, and its button plays it. Under its title stands
/// [detail], else its year or an episode's place in its show. [onChanged] runs as
/// [MediaItemGrid]'s does.
Widget mediaPageCard(
  BuildContext pageContext,
  MediaPlace place,
  MediaItem item, {
  required VoidCallback onChanged,
  String? detail,
}) => Builder(
  // The menu needs the card's own context, and the player one that outlives the card.
  builder: (cardContext) => MediaItemCard(
    mediaServers: place.mediaServers,
    recordId: place.record.id,
    item: item,
    detail:
        detail ??
        (item.kind == MediaItemKind.episode
            ? episodeName(cardContext, item)
            // A year is a name, not an amount: no digit grouping.
            : item.year?.toString()),
    onTap: () async {
      await Navigator.of(pageContext).push(
        MaterialPageRoute<void>(
          builder: (_) => item.kind == MediaItemKind.show
              ? MediaShowScreen(place: place, show: item)
              : MediaItemScreen(place: place, item: item),
        ),
      );
      onChanged();
    },
    onLongPress: () => offerMediaMenu(
      cardContext,
      pageContext,
      place,
      item,
      onChanged: onChanged,
    ),
    action: mediaPlayAction(pageContext, place, item, onClosed: onChanged),
  ),
);
