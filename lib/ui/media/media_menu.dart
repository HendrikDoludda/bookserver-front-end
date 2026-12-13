import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/card_menu.dart';
import 'package:material_ui/material_ui.dart';

/// Offers marking [item] watched — a show or a season with every episode in it — or unwatched
/// once it is, in a menu over the card [cardContext] built; a show or a season the user watched
/// part of offers both. Once the server has the mark, [onChanged] runs; a mark it refuses says so.
Future<void> offerMediaMenu(
  BuildContext cardContext,
  MediaServersController mediaServers,
  String recordId,
  MediaItem item, {
  required VoidCallback onChanged,
}) async {
  final partly = !item.played && (item.watched ?? 0) > 0;
  final watched = await showCardMenu<bool>(cardContext, [
    if (!item.played)
      PopupMenuItem(
        value: true,
        child: Text(cardContext.t('media.mark_watched')),
      ),
    if (item.played || partly)
      PopupMenuItem(
        value: false,
        child: Text(cardContext.t('media.mark_unwatched')),
      ),
  ]);
  if (watched == null || !cardContext.mounted) {
    return;
  }
  // Taken before the wait: the card may be gone by the time the mark fails.
  final messenger = ScaffoldMessenger.of(cardContext);
  final notSaved = cardContext.t('media.mark_not_saved');
  try {
    await mediaServers.ask(
      recordId,
      (server) => server.setPlayed(item, played: watched),
    );
    onChanged();
  } on Exception {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(notSaved)));
  }
}
