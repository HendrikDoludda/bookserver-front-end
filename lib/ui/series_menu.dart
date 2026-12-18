import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/card_menu.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/manage/confirm_delete.dart';
import 'package:bookserver/ui/manage/edit_menu.dart';
import 'package:bookserver/ui/size_text.dart';
import 'package:material_ui/material_ui.dart';

/// What a series card's menu does.
enum _SeriesAction { plan, unplan, download, deleteDownload, edit }

/// Offers what can be done with [series], in a menu over the card [cardContext] built: adding it
/// to the user's plan to read, or removing it once it is on it — unless the server has no plans —
/// downloading its books not downloaded yet, deleting those downloaded, and for an admin Edit.
/// Once the server has the change, or a saved edit, [onChanged] runs; a change it refuses says
/// so. With nothing to offer, no menu opens.
Future<void> offerSeriesMenu(
  BuildContext cardContext,
  SessionController session,
  Series series, {
  required bool isAdmin,
  required VoidCallback onChanged,
  required DownloadsController downloads,
}) async {
  final plan = switch (series.planned) {
    true => _SeriesAction.unplan,
    false => _SeriesAction.plan,
    null => null,
  };
  final downloaded = downloads.ready ? downloads.booksOf(series.id).length : 0;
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
    if (downloads.ready && downloaded < series.bookCount)
      PopupMenuItem(
        value: _SeriesAction.download,
        child: Text(cardContext.t('browse.download')),
      ),
    if (downloaded > 0)
      PopupMenuItem(
        value: _SeriesAction.deleteDownload,
        child: Text(cardContext.t('browse.download_delete')),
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
  if (chosen == _SeriesAction.download) {
    await _download(cardContext, session, series, downloads);
    return;
  }
  if (chosen == _SeriesAction.deleteDownload) {
    if (await confirmDelete(
      cardContext,
      titleKey: 'browse.download_delete_question',
      explanationKey: 'browse.download_delete_explanation',
      count: downloaded,
    )) {
      await downloads.deleteSeries(series.id);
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

/// Downloads every book of [series] not downloaded or on its way yet, in reading order, after a
/// question with how many — and their size, when the server knows each one's.
Future<void> _download(
  BuildContext cardContext,
  SessionController session,
  Series series,
  DownloadsController downloads,
) async {
  final messenger = ScaffoldMessenger.of(cardContext);
  final catalog = CatalogScope.of(cardContext);
  final List<Book> books;
  try {
    books = await session.authorized(
      (api, sessionToken) => BrowseApi(api).booksOf(series.id, sessionToken),
    );
  } on Exception catch (error) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(catalog.text(errorTextKey(error, catalog)))),
      );
    return;
  }
  final wanted = [
    for (final book in books)
      if (book.format != BookFormat.unsupported &&
          !book.format.isAudio &&
          downloads.stored(book.id) == null &&
          switch (downloads.jobOf(book.id)?.phase) {
            DownloadPhase.waiting || DownloadPhase.running => false,
            DownloadPhase.failed || null => true,
          })
        book,
  ];
  if (wanted.isEmpty || !cardContext.mounted) {
    return;
  }
  final sizes = [for (final book in wanted) book.fileSize];
  final size = sizes.contains(null)
      ? null
      : sizes.fold<int>(0, (sum, size) => sum + size!);
  final confirmed = await confirmDelete(
    cardContext,
    titleKey: 'browse.download_series_question',
    explanationKey: size == null
        ? 'browse.download_series_explanation'
        : 'browse.download_series_size',
    confirmKey: 'browse.download',
    values: {if (size != null) 'size': sizeText(cardContext, size)},
    count: wanted.length,
  );
  if (confirmed) {
    downloads.download(wanted, seriesId: series.id);
  }
}
