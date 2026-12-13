import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/ui/cover_grid.dart';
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
class MediaItemGrid extends StatefulWidget {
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
  State<MediaItemGrid> createState() => _MediaItemGridState();
}

class _MediaItemGridState extends State<MediaItemGrid> {
  Future<void> _open(MediaItem item) async {
    final place = widget.place;
    // Taken before the wait: the list may be built anew by the time the page closes.
    final onChanged = widget.onChanged;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => item.kind == MediaItemKind.show
            ? MediaShowScreen(place: place, show: item)
            : MediaItemScreen(place: place, item: item),
      ),
    );
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final place = widget.place;
    final items = widget.items;
    return CoverGrid(
      controller: widget.controller,
      itemCount: items.length,
      withDetail: true,
      itemBuilder: (context, index) {
        final item = items[index];
        // The grid builds every card in its own context: the menu needs the card's.
        return Builder(
          builder: (cardContext) => MediaItemCard(
            mediaServers: place.mediaServers,
            recordId: place.record.id,
            item: item,
            // A year is a name, not an amount: no digit grouping.
            detail: item.year?.toString(),
            onTap: () => _open(item),
            onLongPress: () => offerMediaMenu(
              cardContext,
              place.mediaServers,
              place.record.id,
              item,
              onChanged: widget.onChanged,
            ),
            action: mediaPlayAction(
              this.context,
              place,
              item,
              onClosed: widget.onChanged,
            ),
          ),
        );
      },
    );
  }
}
