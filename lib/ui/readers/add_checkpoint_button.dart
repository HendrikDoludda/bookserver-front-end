import 'dart:async';

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/manage_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/checkpoint_dialog.dart';
import 'package:bookserver/ui/checkpoint_list.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:material_ui/material_ui.dart';

/// The reader bar's button that adds a checkpoint to the book [bookId] at the place on screen, for
/// an admin ([account]) reading a book of a series: it asks for the checkpoint's name, description
/// and the series' arc it falls under, and says once it is added.
class AddCheckpointButton extends StatelessWidget {
  const AddCheckpointButton({
    super.key,
    required this.session,
    required this.account,
    required this.bookId,
    required this.seriesId,
    required this.place,
  });

  final SessionController session;
  final AccountController? account;
  final int bookId;

  /// Null for a book outside any series, which shows no checkpoints.
  final int? seriesId;

  /// The place on screen as the button is pressed: a page, or a flowing EPUB's block of its count.
  final StartAt Function() place;

  @override
  Widget build(BuildContext context) {
    final account = this.account;
    final seriesId = this.seriesId;
    if (account == null || seriesId == null) {
      return const SizedBox.shrink();
    }
    return ListenableBuilder(
      listenable: account,
      builder: (context, _) => account.isAdmin
          ? IconButton(
              icon: const Icon(Icons.flag_outlined),
              tooltip: context.t('browse.checkpoint_add'),
              onPressed: () => unawaited(_add(context, seriesId)),
            )
          : const SizedBox.shrink(),
    );
  }

  /// Loads the series' arcs to choose from, then asks for the checkpoint and adds it at the place
  /// on screen as the button was pressed.
  Future<void> _add(BuildContext context, int seriesId) async {
    final at = place();
    final messenger = ScaffoldMessenger.of(context);
    final catalog = CatalogScope.of(context);
    void say(String text) => messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
    final List<Checkpoint> checkpoints;
    try {
      checkpoints = await session.authorized(
        (api, sessionToken) =>
            BrowseApi(api).checkpointsOf(seriesId, sessionToken),
      );
    } on Exception catch (error) {
      say(catalog.text(errorTextKey(error, catalog)));
      return;
    }
    if (!context.mounted) {
      return;
    }
    var added = false;
    await showCheckpointDialog(
      context,
      title: context.t('browse.checkpoint_add'),
      at: switch (at.total) {
        null => context.t('browse.checkpoint_at_page', {
          'page': context.number(at.position + 1),
        }),
        _ => context.t('browse.checkpoint_at_text'),
      },
      arcs: [
        for (final (:checkpoint, :sub) in storyOrder(checkpoints))
          if (!sub) checkpoint,
      ],
      save: (fields) async {
        await session.authorized(
          (api, sessionToken) => ManageApi(api).addCheckpoint(
            sessionToken,
            bookId,
            name: fields.name,
            description: fields.description,
            position: at.position,
            total: at.total,
            parentId: fields.arcId,
          ),
        );
        added = true;
      },
    );
    if (added) {
      say(catalog.text('browse.checkpoint_added'));
    }
  }
}
