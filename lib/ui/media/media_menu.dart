import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/card_menu.dart';
import 'package:bookserver/ui/media/media_collection_choices.dart';
import 'package:bookserver/ui/media/media_online_details.dart';
import 'package:bookserver/ui/media/media_place.dart';
import 'package:bookserver/ui/media/media_plan.dart';
import 'package:material_ui/material_ui.dart';

/// Offers marking [item] watched — a show or a season with every episode in it — or unwatched
/// once it is, in a menu over the card [cardContext] built on the page [pageContext] is of; a show
/// or a season the user watched part of offers both. A movie or a show of the book server's goes on
/// the plan to watch here, or off it, and an admin gets [_adminChoices] too. Once the server has the
/// change, [onChanged] runs; one it refuses says so.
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
    ...planChoices(pageContext, place, item, onChanged: onChanged),
    ..._adminChoices(pageContext, place, item, onChanged),
  ]);
  if (pageContext.mounted) {
    chosen?.call();
  }
}

/// An admin's choices about a movie or a show of the book server's own: the collections it is in and
/// its online details.
List<PopupMenuEntry<VoidCallback>> _adminChoices(
  BuildContext context,
  MediaPlace place,
  MediaItem item,
  VoidCallback onChanged,
) => [
  ...collectionChoices(context, place, item, onChanged: onChanged),
  ...onlineDetailsChoices(context, place, item, onChanged: onChanged),
];

/// [_adminChoices] as a button for the top bar of the item's page; null without any.
Widget? mediaAdminButton(
  BuildContext context,
  MediaPlace place,
  MediaItem item, {
  required VoidCallback onChanged,
}) {
  final choices = _adminChoices(context, place, item, onChanged);
  return choices.isEmpty
      ? null
      : PopupMenuButton<VoidCallback>(
          tooltip: context.t('player.more'),
          itemBuilder: (_) => choices,
          onSelected: (choice) => choice(),
        );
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
