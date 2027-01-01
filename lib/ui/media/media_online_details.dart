import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/video_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/manage/confirm_delete.dart';
import 'package:bookserver/ui/manage/video_candidates_screen.dart';
import 'package:bookserver/ui/media/media_place.dart';
import 'package:material_ui/material_ui.dart';

/// An admin's choices about where the details of [item] come from, a movie or a show of the book
/// server's own: finding its entry online, and forgetting it once there is one. None for a member,
/// or for anything else. [onChanged] runs once the server has the change. [context] is the page's,
/// which outlives the menu.
List<PopupMenuEntry<VoidCallback>> onlineDetailsChoices(
  BuildContext context,
  MediaPlace place,
  MediaItem item, {
  required VoidCallback onChanged,
}) => [
  if (place.account.isAdmin &&
      place.record is BookServerEntry &&
      (item.kind == MediaItemKind.movie ||
          item.kind == MediaItemKind.show)) ...[
    PopupMenuItem(
      value: () => _find(context, place, item, onChanged),
      child: Text(context.t('media.find_details')),
    ),
    if (item.matched)
      PopupMenuItem(
        value: () => _forget(context, place, item, onChanged),
        child: Text(context.t('media.forget_details')),
      ),
  ],
];

/// [onlineDetailsChoices] as a button for the top bar of the item's page; null without any.
Widget? onlineDetailsButton(
  BuildContext context,
  MediaPlace place,
  MediaItem item, {
  required VoidCallback onChanged,
}) {
  final choices = onlineDetailsChoices(
    context,
    place,
    item,
    onChanged: onChanged,
  );
  return choices.isEmpty
      ? null
      : PopupMenuButton<VoidCallback>(
          tooltip: context.t('player.more'),
          itemBuilder: (_) => choices,
          onSelected: (choice) => choice(),
        );
}

Future<void> _find(
  BuildContext context,
  MediaPlace place,
  MediaItem item,
  VoidCallback onChanged,
) async {
  final matched = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (_) => VideoCandidatesScreen(session: place.session, item: item),
    ),
  );
  if (matched == true) {
    onChanged();
  }
}

Future<void> _forget(
  BuildContext context,
  MediaPlace place,
  MediaItem item,
  VoidCallback onChanged,
) async {
  final confirmed = await confirmDelete(
    context,
    titleKey: 'media.forget_details_question',
    explanationKey: 'media.forget_details_explanation',
    confirmKey: 'media.forget_details_confirm',
    values: {'title': item.title},
  );
  if (!confirmed || !context.mounted) {
    return;
  }
  final messenger = ScaffoldMessenger.of(context);
  final catalog = CatalogScope.of(context);
  try {
    await place.session.authorized(
      (api, token) => VideoApi(api).forgetEntry(token, item.id),
    );
  } on Exception catch (error) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(catalog.text(errorTextKey(error, catalog)))),
      );
    return;
  }
  onChanged();
}
