import 'dart:async';

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/readers/open_book.dart';
import 'package:material_ui/material_ui.dart';

/// The Continue button on book series [seriesId]'s card: it opens the book the user is on at their
/// place — a finished one at its start — and calls [onClosed] once the reader closes; a failure,
/// or a series without books, says so.
CardAction continueSeries(
  BuildContext context, {
  required SessionController session,
  required int seriesId,
  required AccountController account,
  required DownloadsController downloads,
  required AudiobookPlayer audiobooks,
  required VoidCallback onClosed,
}) => CardAction(
  icon: Icons.play_arrow,
  label: context.t('browse.continue_series'),
  onPressed: () async {
    final messenger = ScaffoldMessenger.of(context);
    final catalog = CatalogScope.of(context);
    void say(String key) => messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(catalog.text(key))));
    final Book? book;
    try {
      book = await session.authorized(
        (api, sessionToken) =>
            BrowseApi(api).currentBook(seriesId, sessionToken),
      );
    } on Exception catch (error) {
      say(errorTextKey(error, catalog));
      return;
    }
    if (book == null) {
      say('browse.continue_none');
      return;
    }
    if (!context.mounted) {
      return;
    }
    // Not awaited: the button's spinner shows the book being found, not the time spent reading it.
    unawaited(
      openBook(
        context,
        session,
        book,
        account: account,
        downloads: downloads,
        audiobooks: audiobooks,
      ).then((_) => onClosed()),
    );
  },
);
