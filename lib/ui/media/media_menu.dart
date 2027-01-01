import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/card_menu.dart';
import 'package:bookserver/ui/media/media_online_details.dart';
import 'package:bookserver/ui/media/media_place.dart';
import 'package:material_ui/material_ui.dart';

/// Offers marking [item] watched — a show or a season with every episode in it — or unwatched
/// once it is, in a menu over the card [cardContext] built on the page [pageContext] is of; a show
/// or a season the user watched part of offers both. An admin gets the choices about the item's
/// online details too. Once the server has the change, [onChanged] runs; one it refuses says so.
Future<void> offerMediaMenu(
  BuildContext cardContext,
  BuildContext pageContext,
  MediaPlace place,
  MediaItem item, {
  required VoidCallback onChanged,
}) async {
  final partly = !item.played && (item.watched ?? 0) > 0;
  final chosen = await showCardMenu<VoidCallback>(cardContext, [
    if (!item.played)
      PopupMenuItem(
        value: () => _mark(pageContext, place, item, true, onChanged),
        child: Text(cardContext.t('media.mark_watched')),
      ),
    if (item.played || partly)
      PopupMenuItem(
        value: () => _mark(pageContext, place, item, false, onChanged),
        child: Text(cardContext.t('media.mark_unwatched')),
      ),
    ...onlineDetailsChoices(pageContext, place, item, onChanged: onChanged),
  ]);
  if (pageContext.mounted) {
    chosen?.call();
  }
}

Future<void> _mark(
  BuildContext pageContext,
  MediaPlace place,
  MediaItem item,
  bool watched,
  VoidCallback onChanged,
) async {
  // Taken before the wait: the page may be gone by the time the mark fails.
  final messenger = ScaffoldMessenger.of(pageContext);
  final notSaved = pageContext.t('media.mark_not_saved');
  try {
    await place.mediaServers.ask(
      place.record.id,
      (server) => server.setPlayed(item, played: watched),
    );
    onChanged();
  } on Exception {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(notSaved)));
  }
}
