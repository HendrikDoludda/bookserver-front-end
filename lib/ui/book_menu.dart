import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/books_screen.dart';
import 'package:bookserver/ui/card_menu.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// What a book card's menu does.
enum _BookAction { info, markRead, markUnread }

/// Offers what can be done with [book], in a menu over the card [cardContext] built: Info, when it
/// has a description, and marking it read, or unread once it is. Once the server has a mark,
/// [onMarked] runs; a save the server refuses says so.
Future<void> offerBookMenu(
  BuildContext cardContext,
  SessionController session,
  Book book, {
  required VoidCallback onMarked,
}) async {
  final mark = book.progress.finished
      ? _BookAction.markUnread
      : _BookAction.markRead;
  final chosen = await showCardMenu<_BookAction>(cardContext, [
    if (book.hasDescription)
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
  ]);
  if (chosen == null || !cardContext.mounted) {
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
    onMarked();
  } on Exception {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(notSaved)));
  }
}

/// [book]'s title, its volume or chapter, and its description, which it loads from the book's own
/// answer: no list carries it.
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
            Text(book.title, style: theme.textTheme.titleLarge),
            if (name != book.title)
              Text(name, style: theme.textTheme.titleSmall),
            FutureBuilder(
              future: _details,
              builder: (context, snapshot) => switch (snapshot) {
                AsyncSnapshot(:final Exception error) => Text(
                  context.t(errorTextKey(error, CatalogScope.of(context))),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
                AsyncSnapshot(data: BookDetails(:final description?)) => Text(
                  description,
                  style: theme.textTheme.bodyMedium,
                ),
                AsyncSnapshot(hasData: true) => Text(
                  context.t('browse.no_description'),
                ),
                _ => const LinearProgressIndicator(),
              },
            ),
          ],
        ),
      ),
    );
  }
}
