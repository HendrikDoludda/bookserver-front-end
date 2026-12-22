import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/card_menu.dart';
import 'package:bookserver/ui/manage/edit_menu.dart';
import 'package:bookserver/ui/readers/reading_mode_button.dart';
import 'package:material_ui/material_ui.dart';

/// A choice in a library card's menu.
sealed class _LibraryChoice {
  const _LibraryChoice();
}

/// The user's mode for the library's series; null for none, so each opens as it would without one.
final class _Mode extends _LibraryChoice {
  const _Mode(this.mode);

  final ReadingMode? mode;
}

final class _Edit extends _LibraryChoice {
  const _Edit();
}

/// Offers what can be done with [library], in a menu over the card [cardContext] built: for a
/// library books reads, under the heading "Reading mode", the user's mode for its series — the
/// three modes and Default, the library's own ticked — and for an admin Edit. Once the server has a
/// new mode, [onModeChanged] runs; a mode it refuses says so.
Future<void> offerLibraryMenu(
  BuildContext cardContext,
  SessionController session,
  Library library, {
  required bool isAdmin,
  required VoidCallback onModeChanged,
}) async {
  final theme = Theme.of(cardContext);
  final withModes = library.type.module == 'books';
  if (!withModes && !isAdmin) {
    return;
  }
  final chosen = await showCardMenu<_LibraryChoice>(cardContext, [
    if (withModes) ...[
      PopupMenuItem(
        enabled: false,
        child: Semantics(
          header: true,
          child: Text(
            cardContext.t('reader.mode'),
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
        ),
      ),
      for (final mode in [...ReadingMode.values, null])
        CheckedPopupMenuItem(
          value: _Mode(mode),
          checked: mode == library.mode,
          child: Text(
            cardContext.t(switch (mode) {
              final mode? => modeLabelKey(mode),
              null => 'reader.mode_default',
            }),
          ),
        ),
    ],
    if (isAdmin) ...[
      if (withModes) const PopupMenuDivider(),
      PopupMenuItem(
        value: const _Edit(),
        child: Text(cardContext.t('manage.edit_library')),
      ),
    ],
  ]);
  if (!cardContext.mounted) {
    return;
  }
  switch (chosen) {
    case null:
      return;
    case _Edit():
      await editLibrary(cardContext, session, library);
    case _Mode(:final mode) when mode == library.mode:
      return;
    case _Mode(:final mode):
      // Taken before the wait: the card may be gone by the time the change fails.
      final messenger = ScaffoldMessenger.of(cardContext);
      final notSaved = cardContext.t('reader.mode_not_saved');
      try {
        await session.authorized(
          (api, sessionToken) =>
              BrowseApi(api).setLibraryMode(library.id, mode, sessionToken),
        );
        onModeChanged();
      } on Exception {
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(notSaved)));
      }
  }
}
