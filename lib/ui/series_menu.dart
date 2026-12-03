import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/card_menu.dart';
import 'package:bookserver/ui/manage/edit_menu.dart';
import 'package:material_ui/material_ui.dart';

/// What a series card's menu does.
enum _SeriesAction { plan, unplan, edit }

/// Offers what can be done with [series], in a menu over the card [cardContext] built: adding it
/// to the user's plan to read, or removing it once it is on it — unless the server has no plans —
/// and for an admin Edit. Once the server has the change, or a saved edit, [onChanged] runs; a
/// change it refuses says so. With nothing to offer, no menu opens.
Future<void> offerSeriesMenu(
  BuildContext cardContext,
  SessionController session,
  Series series, {
  required bool isAdmin,
  required VoidCallback onChanged,
}) async {
  final plan = switch (series.planned) {
    true => _SeriesAction.unplan,
    false => _SeriesAction.plan,
    null => null,
  };
  final items = [
    if (plan != null)
      PopupMenuItem(
        value: plan,
        child: Text(
          cardContext.t(
            plan == _SeriesAction.plan
                ? 'browse.plan_add'
                : 'browse.plan_remove',
          ),
        ),
      ),
    if (isAdmin)
      PopupMenuItem(
        value: _SeriesAction.edit,
        child: Text(cardContext.t('manage.edit_series')),
      ),
  ];
  if (items.isEmpty) {
    return;
  }
  final chosen = await showCardMenu<_SeriesAction>(cardContext, items);
  if (chosen == null || !cardContext.mounted) {
    return;
  }
  if (chosen == _SeriesAction.edit) {
    if (await editSeries(cardContext, session, series)) {
      onChanged();
    }
    return;
  }
  // Taken before the wait: the card may be gone by the time the change fails.
  final messenger = ScaffoldMessenger.of(cardContext);
  final notSaved = cardContext.t('browse.plan_not_saved');
  try {
    await session.authorized(
      (api, sessionToken) => BrowseApi(api).setPlanned(
        series.id,
        sessionToken,
        planned: chosen == _SeriesAction.plan,
      ),
    );
    onChanged();
  } on Exception {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(notSaved)));
  }
}
