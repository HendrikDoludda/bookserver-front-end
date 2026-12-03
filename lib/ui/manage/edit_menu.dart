import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/manage_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/card_menu.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/manage/library_form_screen.dart';
import 'package:bookserver/ui/manage/series_form_screen.dart';
import 'package:material_ui/material_ui.dart';

/// Offers an admin to edit [library] in a menu over the card [cardContext] built: Edit opens the
/// library's form as the server holds it. Answers whether the form saved, or the library turned
/// out to be gone — either way, a list that shows it should load again.
Future<bool> offerLibraryEdit(
  BuildContext cardContext,
  SessionController session,
  Library library,
) => _offerEdit<ManagedLibrary>(
  cardContext,
  labelKey: 'manage.edit_library',
  load: () =>
      session.authorized((api, token) => ManageApi(api).libraries(token)),
  isIt: (managed) => managed.id == library.id,
  form: (managed) => LibraryFormScreen(session: session, library: managed),
);

/// Opens the form of [series], whose card built [cardContext], as the server holds it. Answers
/// whether the form saved, or the series turned out to be gone — either way, a list that shows it
/// should load again.
Future<bool> editSeries(
  BuildContext cardContext,
  SessionController session,
  Series series,
) => _edit<ManagedSeries>(
  cardContext,
  load: () =>
      session.authorized((api, token) => ManageApi(api).allSeries(token)),
  isIt: (managed) => managed.id == series.id,
  form: (managed) => SeriesFormScreen(session: session, series: managed),
);

/// Edit in a menu over the card, which then [_edit]s the card's own.
Future<bool> _offerEdit<T>(
  BuildContext cardContext, {
  required String labelKey,
  required Future<List<T>> Function() load,
  required bool Function(T managed) isIt,
  required Widget Function(T managed) form,
}) async {
  final edit = await showCardMenu<bool>(cardContext, [
    PopupMenuItem(value: true, child: Text(cardContext.t(labelKey))),
  ]);
  if (edit != true || !cardContext.mounted) {
    return false;
  }
  return _edit(cardContext, load: load, isIt: isIt, form: form);
}

/// [load] lists what an admin manages, [isIt] finds the card's own in it, and [form] edits that. A
/// list that doesn't load, or lacks it, says so.
Future<bool> _edit<T>(
  BuildContext cardContext, {
  required Future<List<T>> Function() load,
  required bool Function(T managed) isIt,
  required Widget Function(T managed) form,
}) async {
  // Taken before the wait: the card may be gone by the time the list is in.
  final navigator = Navigator.of(cardContext);
  final messenger = ScaffoldMessenger.of(cardContext);
  final catalog = CatalogScope.of(cardContext);
  final List<T> all;
  try {
    all = await load();
  } on Exception catch (error) {
    _say(messenger, catalog.text(errorTextKey(error, catalog)));
    return false;
  }
  if (all.where(isIt).firstOrNull case final managed?) {
    final saved = await navigator.push<bool>(
      MaterialPageRoute(builder: (_) => form(managed)),
    );
    return saved ?? false;
  }
  _say(messenger, catalog.text('errors.not_found'));
  return true;
}

void _say(ScaffoldMessengerState messenger, String text) => messenger
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text)));
