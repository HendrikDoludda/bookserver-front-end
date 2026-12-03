import 'dart:math' as math;

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter/foundation.dart';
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

/// The reader bar's contents button: it opens the book's own [rows] in a sheet, indented by depth,
/// with the [chapters] added by hand among them as they change, and choosing one closes the sheet
/// and goes there — a chapter to its page through [goToPage]. It shows while there is a row to
/// list and, in a book that takes chapters, always for an admin ([account]).
class ContentsButton extends StatelessWidget {
  const ContentsButton({
    super.key,
    required this.rows,
    this.chapters,
    this.goToPage,
    this.account,
  }) : assert(chapters == null || goToPage != null, 'a chapter goes somewhere');

  final List<ContentsRow> rows;

  /// The chapters an admin added to the book; null for a book that takes none.
  final ValueListenable<List<Chapter>>? chapters;
  final ValueChanged<int>? goToPage;
  final AccountController? account;

  @override
  Widget build(BuildContext context) {
    final chapters = this.chapters;
    return ListenableBuilder(
      listenable: Listenable.merge([chapters, account]),
      builder: (context, _) {
        final none = rows.isEmpty && (chapters?.value.isEmpty ?? true);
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
            builder: (context) => chapters == null
                ? _Contents(rows: rows)
                : ValueListenableBuilder(
                    valueListenable: chapters,
                    builder: (context, added, _) => _Contents(
                      rows: withChapters(rows, added, goToPage: goToPage!),
                    ),
                  ),
          ),
        );
      },
    );
  }
}

class _Contents extends StatelessWidget {
  const _Contents({required this.rows});

  final List<ContentsRow> rows;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Spacing.medium),
          child: Text(
            context.t('reader.contents'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),
        Flexible(
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: rows.length,
            itemBuilder: (context, index) {
              final row = rows[index];
              final go = row.go;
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
              );
            },
          ),
        ),
      ],
    );
  }
}
