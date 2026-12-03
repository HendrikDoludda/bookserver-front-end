import 'dart:async';
import 'dart:math' as math;

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/chapter_list.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// One row of a book's contents: its title, how deep it lies, and what choosing it does — null for
/// a row that goes nowhere, which shows but can't be chosen — with the [page] it goes to, counted
/// from 0, and the [chapter] it shows when an admin added it by hand.
@immutable
class ContentsRow {
  const ContentsRow({
    required this.title,
    this.depth = 0,
    this.go,
    this.page,
    this.chapter,
  });

  final String title;
  final int depth;
  final VoidCallback? go;
  final int? page;
  final Chapter? chapter;
}

/// The rows of a tree of contents [entries], each entry followed by the ones beneath it, one
/// level deeper; [titleOf], [childrenOf], [goOf] and [pageOf] read an entry.
List<ContentsRow> contentsRows<T>(
  List<T> entries, {
  required String Function(T entry) titleOf,
  required List<T> Function(T entry) childrenOf,
  required VoidCallback? Function(T entry) goOf,
  int? Function(T entry)? pageOf,
  int depth = 0,
}) => [
  for (final entry in entries) ...[
    ContentsRow(
      title: titleOf(entry),
      depth: depth,
      go: goOf(entry),
      page: pageOf?.call(entry),
    ),
    ...contentsRows(
      childrenOf(entry),
      titleOf: titleOf,
      childrenOf: childrenOf,
      goOf: goOf,
      pageOf: pageOf,
      depth: depth + 1,
    ),
  ],
];

/// [rows], a book's own contents, with [chapters] added by hand among them in page order, each
/// going to its page through [goToPage]. The book's own entries keep the rows beneath them: a
/// chapter comes before the first top-level entry whose rows' lowest page lies after its own —
/// after one that starts on its page — and an entry whose rows go to no page keeps its place.
List<ContentsRow> withChapters(
  List<ContentsRow> rows,
  List<Chapter> chapters, {
  required ValueChanged<int> goToPage,
}) {
  final added = [...chapters]
    ..sort(
      (a, b) =>
          a.page != b.page ? a.page.compareTo(b.page) : a.id.compareTo(b.id),
    );
  ContentsRow rowOf(Chapter chapter) => ContentsRow(
    title: chapter.name,
    go: () => goToPage(chapter.page),
    page: chapter.page,
    chapter: chapter,
  );
  final merged = <ContentsRow>[];
  var next = 0;
  var start = 0;
  while (start < rows.length) {
    var end = start + 1;
    while (end < rows.length && rows[end].depth > rows[start].depth) {
      end++;
    }
    final entry = rows.sublist(start, end);
    final pages = entry.map((row) => row.page).nonNulls;
    if (pages.isNotEmpty) {
      final first = pages.reduce(math.min);
      while (next < added.length && added[next].page < first) {
        merged.add(rowOf(added[next++]));
      }
    }
    merged.addAll(entry);
    start = end;
  }
  return [...merged, for (final chapter in added.skip(next)) rowOf(chapter)];
}

/// What a reader hands its contents for a book that takes chapters: the chapters an admin added
/// ([list]), where one goes ([goTo], a page counted from 0), and for adding one the page on screen
/// — of two side by side, the first — and how many pages the book has.
@immutable
class ReaderChapters {
  const ReaderChapters({
    required this.list,
    required this.goTo,
    required this.pageOnScreen,
    required this.pageCount,
  });

  final ChapterList list;
  final ValueChanged<int> goTo;

  /// Counted from 0, asked for as the sheet opens a dialog.
  final int Function() pageOnScreen;
  final int pageCount;
}

/// The reader bar's contents button: it opens the book's own [rows] in a sheet, indented by depth,
/// with the [chapters] added by hand among them as they change, and choosing one closes the sheet
/// and goes there. It shows while there is a row to list and, in a book that takes chapters,
/// always for an admin ([account]), who adds, edits and removes chapters in the sheet.
class ContentsButton extends StatelessWidget {
  const ContentsButton({
    super.key,
    required this.rows,
    this.chapters,
    this.account,
  });

  final List<ContentsRow> rows;

  /// Null for a book that takes none: a flowing EPUB.
  final ReaderChapters? chapters;
  final AccountController? account;

  @override
  Widget build(BuildContext context) {
    final chapters = this.chapters;
    return ListenableBuilder(
      listenable: Listenable.merge([chapters?.list, account]),
      builder: (context, _) {
        final none = rows.isEmpty && (chapters?.list.value.isEmpty ?? true);
        final admin = chapters != null && (account?.isAdmin ?? false);
        if (none && !admin) {
          return const SizedBox.shrink();
        }
        return IconButton(
          icon: const Icon(Icons.toc),
          tooltip: context.t('reader.contents'),
          onPressed: () => showModalBottomSheet<void>(
            context: context,
            showDragHandle: true,
            builder: (context) =>
                _Contents(rows: rows, chapters: chapters, account: account),
          ),
        );
      },
    );
  }
}

class _Contents extends StatefulWidget {
  const _Contents({required this.rows, this.chapters, this.account});

  final List<ContentsRow> rows;
  final ReaderChapters? chapters;
  final AccountController? account;

  @override
  State<_Contents> createState() => _ContentsState();
}

class _ContentsState extends State<_Contents> {
  /// Why the last removal was refused; none until one is.
  String? _refusal;

  /// Asks for a new chapter, starting at the page on screen.
  Future<void> _add(ReaderChapters chapters) => _ask(
    title: context.t('reader.chapter_add'),
    name: '',
    page: chapters.pageOnScreen(),
    count: chapters.pageCount,
    save: (name, page) => chapters.list.add(name: name, page: page),
  );

  Future<void> _edit(ReaderChapters chapters, Chapter chapter) => _ask(
    title: context.t('reader.chapter_edit'),
    name: chapter.name,
    page: chapter.page,
    count: chapters.pageCount,
    save: (name, page) => chapters.list.change(chapter, name: name, page: page),
  );

  Future<void> _ask({
    required String title,
    required String name,
    required int page,
    required int count,
    required Future<void> Function(String name, int page) save,
  }) {
    setState(() => _refusal = null);
    return showDialog<void>(
      context: context,
      builder: (context) => _ChapterDialog(
        title: title,
        name: name,
        page: page,
        count: count,
        save: save,
      ),
    );
  }

  Future<void> _remove(ReaderChapters chapters, Chapter chapter) async {
    setState(() => _refusal = null);
    try {
      await chapters.list.remove(chapter);
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _refusal = context.t(
            errorTextKey(error, CatalogScope.of(context)),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final chapters = widget.chapters;
    return ListenableBuilder(
      listenable: Listenable.merge([chapters?.list, widget.account]),
      builder: (context, _) {
        final admin = chapters != null && (widget.account?.isAdmin ?? false);
        final rows = chapters == null
            ? widget.rows
            : withChapters(
                widget.rows,
                chapters.list.value,
                goToPage: chapters.goTo,
              );
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Spacing.medium),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      context.t('reader.contents'),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  if (admin)
                    TextButton.icon(
                      onPressed: () => unawaited(_add(chapters)),
                      icon: const Icon(Icons.add),
                      label: Text(context.t('reader.chapter_add')),
                    ),
                ],
              ),
            ),
            if (_refusal case final refusal?)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Spacing.medium),
                child: Text(
                  refusal,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: rows.length,
                itemBuilder: (context, index) {
                  final row = rows[index];
                  final go = row.go;
                  final chapter = row.chapter;
                  return ListTile(
                    contentPadding: EdgeInsetsDirectional.only(
                      start: Spacing.medium + row.depth * Spacing.large,
                      end: Spacing.medium,
                    ),
                    title: Text(row.title),
                    enabled: go != null,
                    onTap: go == null
                        ? null
                        : () {
                            Navigator.of(context).pop();
                            go();
                          },
                    trailing: admin && chapter != null
                        ? Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.edit_outlined),
                                tooltip: context.t('reader.chapter_edit'),
                                onPressed: () =>
                                    unawaited(_edit(chapters, chapter)),
                              ),
                              IconButton(
                                icon: const Icon(Icons.delete_outline),
                                tooltip: context.t('manage.remove'),
                                onPressed: () =>
                                    unawaited(_remove(chapters, chapter)),
                              ),
                            ],
                          )
                        : null,
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The server's limit for a name.
const _longestName = 200;

/// Asks for a chapter's [name] and the page it starts on, numbered as the reader's "Page X of Y"
/// numbers pages — 1 to [count], starting at [page], which counts from 0 — and saves them through
/// [save], the page counted from 0 again. What can't be saved says so under its field; a refusal
/// says why and keeps what was typed.
class _ChapterDialog extends StatefulWidget {
  const _ChapterDialog({
    required this.title,
    required this.name,
    required this.page,
    required this.count,
    required this.save,
  });

  final String title;
  final String name;
  final int page;
  final int count;
  final Future<void> Function(String name, int page) save;

  @override
  State<_ChapterDialog> createState() => _ChapterDialogState();
}

class _ChapterDialogState extends State<_ChapterDialog> {
  late final _name = TextEditingController(text: widget.name);
  late final _page = TextEditingController(text: '${widget.page + 1}');
  String? _nameError;
  String? _pageError;
  String? _refusal;
  var _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _page.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _name.text.trim();
    final page = int.tryParse(_page.text.trim());
    // As the server counts a name: in Unicode code points.
    final nameFits = name.isNotEmpty && name.runes.length <= _longestName;
    final pageFits = page != null && page >= 1 && page <= widget.count;
    setState(() {
      _nameError = nameFits ? null : context.t('errors.invalid_name');
      _pageError = pageFits
          ? null
          : context.t('reader.chapter_page_range', {'count': widget.count});
      _refusal = null;
    });
    if (!nameFits || !pageFits) {
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.save(name, page - 1);
      if (mounted) {
        Navigator.of(context).pop();
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _refusal = context.t(errorTextKey(error, CatalogScope.of(context)));
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _name,
            autofocus: true,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              labelText: context.t('reader.chapter_name'),
              errorText: _nameError,
            ),
          ),
          const SizedBox(height: Spacing.medium),
          TextField(
            controller: _page,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: context.t('reader.chapter_page'),
              errorText: _pageError,
            ),
            onSubmitted: (_) => unawaited(_submit()),
          ),
          if (_refusal case final refusal?) ...[
            const SizedBox(height: Spacing.medium),
            Text(
              refusal,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.t('manage.cancel')),
        ),
        FilledButton(
          onPressed: _saving ? null : () => unawaited(_submit()),
          child: Text(context.t('manage.save')),
        ),
      ],
    );
  }
}
