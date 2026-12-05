import 'dart:async';

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/library_type.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/cover.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/library_sidebar.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/book_menu.dart';
import 'package:bookserver/ui/metadata_source.dart';
import 'package:bookserver/ui/open_link.dart';
import 'package:bookserver/ui/preferences_scope.dart';
import 'package:bookserver/ui/readers/open_book.dart';
import 'package:bookserver/ui/sort_and_filter.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:bookserver/ui/user_menu.dart';
import 'package:material_ui/material_ui.dart';

/// A series' books, in the order the device keeps and through the filter chosen while the screen
/// is open, with the [libraries] to switch to beside them, and above them the series' cover, its
/// name and what is known about it, also when the filter leaves no books. Each book shows how far the user has read it; a long press marks it read or unread, and
/// lets an admin edit it. A bookmark in the top bar puts the series on the user's plan to read, or
/// takes it off.
class BooksScreen extends StatefulWidget {
  const BooksScreen({
    super.key,
    required this.session,
    required this.catalogs,
    required this.account,
    required this.library,
    required this.libraries,
    required this.series,
  });

  final SessionController session;
  final CatalogController catalogs;
  final AccountController account;

  /// The library the series was opened from.
  final Library library;

  /// Every library, as the library grid loaded them.
  final List<Library> libraries;
  final Series series;

  @override
  State<BooksScreen> createState() => _BooksScreenState();
}

class _BooksScreenState extends State<BooksScreen> {
  /// Loads the books again, keeping them on screen: a reader closed, a book was marked, or another
  /// order or filter was chosen.
  final _reloads = ValueNotifier(0);

  late PreferencesController _preferences;
  var _readFilter = ReadFilter.all;

  /// The series as the latest load found it, for the header; null until one is in.
  Series? _details;

  /// Counts the loads: a series that comes in for any but the latest is out of date.
  var _loads = 0;

  /// Whether the series is on the user's plan to read, as the latest load or change left it; null
  /// until a load is in, and from a server without plans.
  bool? _planned;

  /// Whether a change to the plan is on its way to the server.
  var _planning = false;

  /// Counts the changes to the plan made here: a load that started before the latest one leaves the
  /// bookmark as that change left it.
  var _planChanges = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _preferences = PreferencesScope.of(context);
  }

  @override
  void dispose() {
    _reloads.dispose();
    super.dispose();
  }

  void _order(BookOrder order) {
    unawaited(_preferences.setBookOrder(order));
    _reloads.value++;
  }

  void _filter(ReadFilter read) {
    setState(() => _readFilter = read);
    _reloads.value++;
  }

  void _showOptions() => showBookOptions(
    context,
    order: _preferences.preferences.bookOrder,
    read: _readFilter,
    onOrder: _order,
    onRead: _filter,
  );

  void _reload() {
    if (mounted) {
      _reloads.value++;
    }
  }

  /// Loads the series, then its books; keeps the series of the latest load only, as the list keeps
  /// its books.
  // Reads the order and the filter when it runs: a change reloads before this screen builds again.
  Future<List<Book>> _load() async {
    final load = ++_loads;
    final planChanges = _planChanges;
    final (series, books) = await widget.session.authorized((
      api,
      sessionToken,
    ) async {
      final browse = BrowseApi(api);
      return (
        await browse.series(widget.series.id, sessionToken),
        await browse.booksOf(
          widget.series.id,
          sessionToken,
          order: _preferences.preferences.bookOrder,
          read: _readFilter,
        ),
      );
    });
    if (load == _loads && mounted) {
      setState(() {
        _details = series;
        if (planChanges == _planChanges) {
          _planned = series.planned;
        }
      });
    }
    return books;
  }

  /// Puts the series on the user's plan to read, or takes it off, and shows the change once the
  /// server has it; a change it refuses says so.
  Future<void> _changePlan() async {
    final planned = !(_planned ?? false);
    // Taken before the wait: the screen may be gone by the time the change fails.
    final messenger = ScaffoldMessenger.of(context);
    final notSaved = context.t('browse.plan_not_saved');
    setState(() => _planning = true);
    try {
      await widget.session.authorized(
        (api, sessionToken) =>
            BrowseApi(api)
                .setPlanned(widget.series.id, sessionToken, planned: planned),
      );
      if (mounted) {
        setState(() {
          _planned = planned;
          _planChanges++;
        });
      }
    } on Exception {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(notSaved)));
    } finally {
      if (mounted) {
        setState(() => _planning = false);
      }
    }
  }

  Future<void> _read(Book book) async {
    await openBook(context, widget.session, book, account: widget.account);
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final filtered = _readFilter != ReadFilter.all;
    final header = SeriesHeader(
      session: session,
      series: _details ?? widget.series,
      heading: context.t(booksHeadingKey(widget.library.type)),
    );
    return ListScreen<Book>(
      title: widget.series.name,
      emptyKey: filtered ? 'browse.books_none_match' : 'browse.books_empty',
      emptyAction: filtered
          ? TextButton(
              onPressed: () => _filter(ReadFilter.all),
              child: Text(context.t('browse.clear_filters')),
            )
          : null,
      emptyHeader: header,
      reloadKey: 'browse.reload',
      reloadOn: _reloads,
      load: _load,
      actions: [
        // Until the series' own answer is in, it can't be told whether the server has plans.
        if (_details == null || _planned != null)
          IconButton(
            isSelected: _planned ?? false,
            icon: const Icon(Icons.bookmark_border),
            selectedIcon: const Icon(Icons.bookmark),
            tooltip: context.t(
              _planned ?? false ? 'browse.plan_remove' : 'browse.plan_add',
            ),
            onPressed: _planned == null || _planning ? null : _changePlan,
          ),
        SortAndFilterButton(filtered: filtered, onPressed: _showOptions),
        UserMenu(
          session: session,
          catalogs: widget.catalogs,
          account: widget.account,
        ),
      ],
      sidebar: LibrarySidebar(
        session: session,
        catalogs: widget.catalogs,
        account: widget.account,
        libraries: widget.libraries,
        current: widget.library,
      ),
      builder: (context, books) => CoverGrid(
        header: header,
        itemCount: books.length,
        withDetail: books.any((book) => _titleLine(book) != null),
        itemBuilder: (context, index) {
          final book = books[index];
          // The grid builds every card in its own context: the menu needs the card's.
          return Builder(
            builder: (cardContext) => CoverCard(
              cover: Cover(session: session, kind: CoverKind.book, id: book.id),
              name: bookName(context, book),
              detail: _titleLine(book),
              progress: readShare(book.progress),
              finished: book.progress.finished,
              onTap: () => _read(book),
              onLongPress: () => offerBookMenu(
                cardContext,
                session,
                book,
                isAdmin: widget.account.isAdmin,
                onChanged: _reload,
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The heading above a series' books, by the type of the library it was opened from.
String booksHeadingKey(LibraryType type) => switch (type) {
  LibraryType.comics || LibraryType.magazines => 'browse.issues',
  LibraryType.books ||
  LibraryType.manga ||
  LibraryType.documents ||
  LibraryType.others => 'browse.volumes',
};

/// The top of a series' screen: its cover beside its name and what is known about it — above
/// them in a narrow window — then [heading] over a divider.
class SeriesHeader extends StatelessWidget {
  const SeriesHeader({
    super.key,
    required this.session,
    required this.series,
    required this.heading,
  });

  final SessionController session;
  final Series series;
  final String heading;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cover = SizedBox(
      width: Covers.maxTileWidth,
      child: Cover(session: session, kind: CoverKind.series, id: series.id),
    );
    final about = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Spacing.small,
      children: [
        Text(series.name, style: theme.textTheme.titleLarge),
        ?SeriesDetails.of(series),
      ],
    );
    final beside = MediaQuery.sizeOf(context).width >= Breakpoints.coverBeside;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (beside)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Spacing.large,
            children: [
              cover,
              Expanded(child: about),
            ],
          )
        else
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Spacing.medium,
            children: [cover, about],
          ),
        const SizedBox(height: Spacing.large),
        Semantics(
          header: true,
          child: Text(heading, style: theme.textTheme.titleMedium),
        ),
        const Divider(),
      ],
    );
  }
}

const _descriptionLines = 4;

/// What is known about a series, as its own answer has it: its years of release and score, its
/// books' authors, its description and its books' tags, and the online source they came from.
class SeriesDetails extends StatelessWidget {
  const SeriesDetails._({
    required this.years,
    required this.score,
    required this.authors,
    required this.description,
    required this.tags,
    required this.provider,
    required this.openLink,
  });

  /// The details of [series], the credit to its source opening links through [openLink]; null
  /// when there are none to show.
  static SeriesDetails? of(
    Series series, {
    OpenLink openLink = openExternally,
  }) {
    final description = series.description?.trim() ?? '';
    final details = SeriesDetails._(
      years: (series.startYear, series.endYear),
      score: series.score,
      authors: series.authors,
      description: description.isEmpty ? null : description,
      tags: series.tags,
      provider: series.metadataProvider,
      openLink: openLink,
    );
    final none =
        series.startYear == null &&
        series.score == null &&
        series.authors.isEmpty &&
        details.description == null &&
        series.tags.isEmpty &&
        series.metadataProvider == null;
    return none ? null : details;
  }

  final (int?, int?) years;
  final int? score;
  final List<String> authors;
  final String? description;
  final List<String> tags;

  /// The server's name of the online source the details came from; null for none.
  final String? provider;
  final OpenLink openLink;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final years = releaseYears(context, this.years.$1, this.years.$2);
    final score = switch (this.score) {
      final score? => context.t('browse.score', {
        'score': context.number(score),
      }),
      null => null,
    };
    final description = this.description;
    return Align(
      alignment: AlignmentDirectional.topStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: Widths.reading),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Spacing.small,
          children: [
            if (years != null) Text(years, style: theme.textTheme.titleSmall),
            if (score != null) Text(score, style: theme.textTheme.titleSmall),
            if (authors.isNotEmpty) Text(authors.join(', ')),
            if (description != null) _Description(description),
            if (tags.isNotEmpty)
              Wrap(
                spacing: Spacing.small,
                runSpacing: Spacing.small,
                children: [
                  for (final tag in tags)
                    Chip(
                      label: Text(tag),
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
            if (provider case final provider?)
              SourceCredit(provider: provider, openLink: openLink),
          ],
        ),
      ),
    );
  }
}

/// A description cut to its first lines, with More to show it whole and Less to cut it again; a
/// short one shows whole, without either.
class _Description extends StatefulWidget {
  const _Description(this.text);

  final String text;

  @override
  State<_Description> createState() => _DescriptionState();
}

class _DescriptionState extends State<_Description> {
  var _whole = false;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyMedium;
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(text: widget.text, style: style),
          maxLines: _descriptionLines,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: constraints.maxWidth);
        final long = painter.didExceedMaxLines;
        painter.dispose();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.text,
              style: style,
              maxLines: _whole ? null : _descriptionLines,
              overflow: _whole ? null : TextOverflow.ellipsis,
            ),
            if (long)
              TextButton(
                onPressed: () => setState(() => _whole = !_whole),
                child: Text(context.t(_whole ? 'browse.less' : 'browse.more')),
              ),
          ],
        );
      },
    );
  }
}

/// Years of release: one year, the first and the last, or the first alone while there is no last;
/// null without a first.
String? releaseYears(BuildContext context, int? start, int? end) =>
    switch ((start, end)) {
      (final start?, final end?) when start == end => context.number(start),
      (final start?, final end?) => context.t('browse.years', {
        'start': context.number(start),
        'end': context.number(end),
      }),
      (final start?, null) => context.t('browse.year_from', {
        'start': context.number(start),
      }),
      _ => null,
    };

/// How far into a book its [progress] lies, from 0 to 1, counting the place on screen as read;
/// null for a book finished or never opened.
double? readShare(Progress progress) => switch (progress) {
  Progress(finished: true) => null,
  Progress(place: (:final position, :final total)) => (position + 1) / total,
  _ => null,
};

/// A book's name within its series: its volume and chapter, or its title when it has neither —
/// its display title, else the one its file name gives.
String bookName(BuildContext context, Book book) =>
    numbersName(context, book.volume, book.chapter) ?? book.shownTitle;

/// A book's [volume] and [chapter] as its name in its series says them, such as "Volume 3"; null
/// when it has neither.
String? numbersName(BuildContext context, int? volume, num? chapter) =>
    switch ((volume, chapter)) {
      (final volume?, final chapter?) => context.t('browse.volume_chapter', {
        'volume': context.number(volume),
        'chapter': context.number(chapter),
      }),
      (final volume?, null) => context.t('browse.volume', {
        'number': context.number(volume),
      }),
      (null, final chapter?) => context.t('browse.chapter', {
        'number': context.number(chapter),
      }),
      (null, null) => null,
    };

/// The line under a book's name in its series: its display title, when its name is its number;
/// null otherwise.
String? _titleLine(Book book) =>
    book.volume == null && book.chapter == null ? null : book.displayTitle;
