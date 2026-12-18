import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/book_names.dart';
import 'package:bookserver/ui/card_menu.dart';
import 'package:bookserver/ui/duration_text.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/format_name.dart';
import 'package:bookserver/ui/manage/book_form_screen.dart';
import 'package:bookserver/ui/size_text.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// What a book card's menu does.
enum _BookAction {
  info,
  markRead,
  markUnread,
  download,
  cancelDownload,
  deleteDownload,
  edit,
}

/// Offers what can be done with [book], in a menu over the card [cardContext] built: Info, marking
/// it read, or unread once it is, downloading it — or stopping its download, trying a failed one
/// again or giving it up, or deleting it once downloaded — and for an admin Edit. Once the server has a mark or a saved edit, [onChanged]
/// runs; a mark the server refuses says so. [seriesId] names the series the book was listed in.
Future<void> offerBookMenu(
  BuildContext cardContext,
  SessionController session,
  Book book, {
  required bool isAdmin,
  required VoidCallback onChanged,
  required DownloadsController downloads,
  int? seriesId,
}) async {
  final mark = book.progress.finished
      ? _BookAction.markUnread
      : _BookAction.markRead;
  final downloadActions = _downloadActions(downloads, book);
  final chosen = await showCardMenu<_BookAction>(cardContext, [
    PopupMenuItem(
      value: _BookAction.info,
      child: Text(cardContext.t('browse.info')),
    ),
    PopupMenuItem(
      value: mark,
      child: Text(
        cardContext.t(
          mark == _BookAction.markRead
              ? 'browse.mark_read'
              : 'browse.mark_unread',
        ),
      ),
    ),
    for (final download in downloadActions)
      PopupMenuItem(
        value: download,
        child: Text(
          cardContext.t(switch (download) {
            _BookAction.cancelDownload => 'browse.download_cancel',
            _BookAction.deleteDownload => 'browse.download_delete',
            _ => 'browse.download',
          }),
        ),
      ),
    if (isAdmin)
      PopupMenuItem(
        value: _BookAction.edit,
        child: Text(cardContext.t('manage.edit_book')),
      ),
  ]);
  if (chosen == null || !cardContext.mounted) {
    return;
  }
  if (chosen == _BookAction.download) {
    downloads.download([book], seriesId: seriesId);
    return;
  }
  if (chosen == _BookAction.cancelDownload) {
    downloads.cancel(book.id);
    return;
  }
  if (chosen == _BookAction.deleteDownload) {
    await downloads.delete(book.id);
    return;
  }
  if (chosen == _BookAction.edit) {
    if (await openBookForm(cardContext, session, book.id)) {
      onChanged();
    }
    return;
  }
  if (chosen == _BookAction.info) {
    await showModalBottomSheet<void>(
      context: cardContext,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _BookInfo(session: session, book: book),
    );
    return;
  }
  // Taken before the wait: the card may be gone by the time the save fails.
  final messenger = ScaffoldMessenger.of(cardContext);
  final notSaved = cardContext.t('browse.mark_not_saved');
  try {
    await session.authorized(
      (api, sessionToken) => BrowseApi(api).saveProgress(
        book.id,
        sessionToken,
        finished: chosen == _BookAction.markRead,
      ),
    );
    onChanged();
  } on Exception {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(notSaved)));
  }
}

/// The download entries [book]'s menu offers: none before the account's downloads are known, nor
/// for a book no reader opens.
List<_BookAction> _downloadActions(DownloadsController downloads, Book book) {
  if (!downloads.ready || book.format == BookFormat.unsupported) {
    return const [];
  }
  if (downloads.stored(book.id) != null) {
    return const [_BookAction.deleteDownload];
  }
  return switch (downloads.jobOf(book.id)?.phase) {
    DownloadPhase.waiting ||
    DownloadPhase.running => const [_BookAction.cancelDownload],
    DownloadPhase.failed => const [
      _BookAction.download,
      _BookAction.cancelDownload,
    ],
    null => const [_BookAction.download],
  };
}

/// [book]'s title and its volume or chapter, then its file — its name, format and size — its
/// length and its description, which it loads from the book's own answer: no list carries all of
/// them.
class _BookInfo extends StatefulWidget {
  const _BookInfo({required this.session, required this.book});

  final SessionController session;
  final Book book;

  @override
  State<_BookInfo> createState() => _BookInfoState();
}

class _BookInfoState extends State<_BookInfo> {
  late final Future<BookDetails> _details = widget.session.authorized(
    (api, sessionToken) => BrowseApi(api).book(widget.book.id, sessionToken),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final book = widget.book;
    final title = book.shownTitle;
    final name = bookName(context, book);
    return ConstrainedBox(
      // A long description scrolls inside the sheet rather than covering the whole screen.
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.8,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          Spacing.medium,
          0,
          Spacing.medium,
          Spacing.large,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.small,
          children: [
            Text(title, style: theme.textTheme.titleLarge),
            if (name != title) Text(name, style: theme.textTheme.titleSmall),
            if (book.narrator case final names?)
              Text(context.t('browse.narrator', {'names': names})),
            FutureBuilder(
              future: _details,
              builder: (context, snapshot) => switch (snapshot) {
                AsyncSnapshot(:final Exception error) => Text(
                  context.t(errorTextKey(error, CatalogScope.of(context))),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
                AsyncSnapshot(data: final details?) => _FileInfo(details),
                _ => const LinearProgressIndicator(),
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// A book's file and length in lines of a label and its value — what the server knows of each —
/// then its description when it has one.
class _FileInfo extends StatelessWidget {
  const _FileInfo(this.details);

  final BookDetails details;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lines = <(String, String)>[
      if (details.fileName case final name?) ('browse.info_file', name),
      if (formatName(context, details.format) case final format?)
        ('browse.info_format', format),
      if (details.fileSize case final size?)
        ('browse.info_size', sizeText(context, size)),
      if (_length(context, details) case final length?)
        ('browse.info_length', length),
    ];
    final labelStyle = theme.textTheme.labelLarge?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final description = details.description;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.medium,
      children: [
        if (lines.isNotEmpty)
          Table(
            columnWidths: const {
              0: IntrinsicColumnWidth(),
              1: FlexColumnWidth(),
            },
            defaultVerticalAlignment: TableCellVerticalAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              for (final (label, value) in lines)
                TableRow(
                  children: [
                    Padding(
                      padding: const EdgeInsetsDirectional.only(
                        end: Spacing.medium,
                        bottom: Spacing.small,
                      ),
                      child: Text(context.t(label), style: labelStyle),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(bottom: Spacing.small),
                      child: Text(value),
                    ),
                  ],
                ),
            ],
          ),
        if (description != null)
          Text(description, style: theme.textTheme.bodyMedium),
      ],
    );
  }
}

/// A book's length: its pages, else a flowing EPUB's words, else an audio book's time; null while
/// the server counted none of them.
String? _length(BuildContext context, BookDetails details) => switch (details) {
  BookDetails(pageCount: final pages?) => context.plural(
    'browse.page_count',
    pages,
  ),
  BookDetails(wordCount: final words?) => context.plural(
    'browse.word_count',
    words,
  ),
  BookDetails(durationMs: final ms?) => lengthText(
    context,
    Duration(milliseconds: ms),
  ),
  _ => null,
};
