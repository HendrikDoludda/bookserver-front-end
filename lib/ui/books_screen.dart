import 'dart:async';

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/library_type.dart';
import 'package:bookserver/data/manage_api.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/checkpoint_dialog.dart';
import 'package:bookserver/ui/checkpoint_list.dart';
import 'package:bookserver/ui/cover.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/download_badge.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/library_sidebar.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/book_menu.dart';
import 'package:bookserver/ui/book_names.dart';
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
/// name, the users' own scores for it and what is known about it, also when the filter leaves no
/// books. Each book shows how far the user has read it; a long press marks it read or unread, and
/// lets an admin edit it. A bookmark in the top bar puts the series on the user's plan to read, or
/// takes it off; the user's score is set, changed and removed under the name. Once the series has a
/// checkpoint — for an admin always — a tab beside the books lists its checkpoints, where an admin
/// adds, edits and removes them.
class BooksScreen extends StatefulWidget {
  const BooksScreen({
    super.key,
    required this.session,
    required this.catalogs,
    required this.account,
    required this.downloads,
    required this.mediaServers,
    required this.library,
    required this.libraries,
    required this.series,
  });

  final SessionController session;
  final CatalogController catalogs;
  final AccountController account;
  final DownloadsController downloads;
  final MediaServersController mediaServers;

  /// The library the series was opened from.
  final Library library;

  /// Every library, as the library grid loaded them.
  final List<Library> libraries;
  final Series series;

  @override
  State<BooksScreen> createState() => _BooksScreenState();
}

class _BooksScreenState extends State<BooksScreen>
    with SingleTickerProviderStateMixin {
  /// Loads the books again, keeping them on screen: a reader closed, a book was marked, or another
  /// order or filter was chosen.
  final _reloads = ValueNotifier(0);

  /// The books' tab, then the checkpoints'.
  late final _tabs = TabController(length: 2, vsync: this)
    ..addListener(_tabChanged);

  /// The series' checkpoints as the latest load found them; null until one is in.
  List<Checkpoint>? _checkpoints;

  /// Every book of the series by its id, as the latest load found them: also those the filter
  /// leaves out, for the checkpoints in them.
  Map<int, Book> _volumes = const {};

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

  /// The users' scores for the series, as the latest load or change left them; null until a load
  /// is in.
  SeriesScores? _scores;

  /// Whether a change to the user's score is on its way to the server.
  var _scoring = false;

  /// Counts the changes to the score made here, as [_planChanges] counts the plan's.
  var _scoreChanges = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _preferences = PreferencesScope.of(context);
  }

  @override
  void dispose() {
    _reloads.dispose();
    _tabs.dispose();
    super.dispose();
  }

  void _tabChanged() => setState(() {});

  /// Whether the tabs show: once the series has a checkpoint, and for an admin always.
  bool get _tabbed =>
      widget.account.isAdmin || (_checkpoints?.isNotEmpty ?? false);

  void _order(BookOrder order) {
    unawaited(_preferences.setBookOrder(order));
    _reloads.value++;
  }

  void _direct(SortDirection direction) {
    unawaited(_preferences.setBookDirection(direction));
    _reloads.value++;
  }

  void _filter(ReadFilter read) {
    setState(() => _readFilter = read);
    _reloads.value++;
  }

  void _showOptions() => showBookOptions(
    context,
    order: _preferences.preferences.bookOrder,
    direction: _preferences.preferences.bookDirection,
    read: _readFilter,
    onOrder: _order,
    onDirection: _direct,
    onRead: _filter,
  );

  void _reload() {
    if (mounted) {
      _reloads.value++;
    }
  }

  /// Loads the series, then its books, then its checkpoints — and when the filter may have left
  /// out books they are in, or an admin may add one to them, every book; keeps the series and
  /// checkpoints of the latest load only, as the list keeps its books.
  // Reads the order and the filter when it runs: a change reloads before this screen builds again.
  Future<List<Book>> _load() async {
    final load = ++_loads;
    final planChanges = _planChanges;
    final scoreChanges = _scoreChanges;
    final read = _readFilter;
    final (series, books, checkpoints, volumes) = await widget.session
        .authorized((api, sessionToken) async {
          final browse = BrowseApi(api);
          final id = widget.series.id;
          final series = await browse.series(id, sessionToken);
          final books = await browse.booksOf(
            id,
            sessionToken,
            order: _preferences.preferences.bookOrder,
            direction: _preferences.preferences.bookDirection,
            read: read,
          );
          final checkpoints = await browse.checkpointsOf(id, sessionToken);
          final volumes =
              read == ReadFilter.all ||
                  (checkpoints.isEmpty && !widget.account.isAdmin)
              ? books
              : await browse.booksOf(id, sessionToken);
          return (series, books, checkpoints, volumes);
        });
    if (load == _loads && mounted) {
      setState(() {
        _details = series;
        _checkpoints = checkpoints;
        _volumes = {for (final volume in volumes) volume.id: volume};
        if (planChanges == _planChanges) {
          _planned = series.planned;
        }
        if (scoreChanges == _scoreChanges) {
          _scores = series.scores;
        }
      });
      // Hidden tabs show the books: shown again, they start there.
      if (!_tabbed) {
        _tabs.index = 0;
      }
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

  /// Offers the scores 1 to 10, and Remove once the user gave one; stores the choice and shows the
  /// scores the server then has. A change it refuses says so.
  Future<void> _changeScore() async {
    final mine = _scores?.mine;
    final choice = await chooseScore(context, current: mine);
    if (choice == null || choice.score == mine || !mounted) {
      return;
    }
    // Taken before the wait: the screen may be gone by the time the change fails.
    final messenger = ScaffoldMessenger.of(context);
    final notSaved = context.t('browse.my_score_not_saved');
    setState(() => _scoring = true);
    try {
      final scores = await widget.session.authorized(
        (api, sessionToken) => BrowseApi(api)
            .setMyScore(widget.series.id, sessionToken, score: choice.score),
      );
      if (mounted) {
        setState(() {
          _scores = scores;
          _scoreChanges++;
        });
      }
    } on Exception {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(notSaved)));
    } finally {
      if (mounted) {
        setState(() => _scoring = false);
      }
    }
  }

  /// The series' arcs in story order: its checkpoints under no other.
  List<Checkpoint> get _arcs => [
    for (final (:checkpoint, :sub) in storyOrder(_checkpoints ?? const []))
      if (!sub) checkpoint,
  ];

  /// Asks for a checkpoint in a volume with pages, at a page, and adds it; without such a volume,
  /// says a flowing EPUB takes one in its reader.
  Future<void> _addCheckpoint() async {
    final volumes = [
      for (final volume in _volumes.values)
        if (volume.hasPages && volume.format != BookFormat.unsupported) volume,
    ];
    if (volumes.isEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(context.t('browse.checkpoint_add_in_reader'))),
        );
      return;
    }
    await showCheckpointDialog(
      context,
      title: context.t('browse.checkpoint_add'),
      volumes: volumes,
      volume: volumes.first,
      page: 0,
      arcs: _arcs,
      save: (fields) async {
        await widget.session.authorized(
          (api, sessionToken) => ManageApi(api).addCheckpoint(
            sessionToken,
            fields.volume!.id,
            name: fields.name,
            description: fields.description,
            position: fields.page!,
            parentId: fields.arcId,
          ),
        );
        _reload();
      },
    );
  }

  /// Asks for [checkpoint]'s new name, description, arc and — in a volume with pages — page, and
  /// changes it; an arc with sub-arcs stays an arc.
  Future<void> _editCheckpoint(Checkpoint checkpoint) async {
    final hasPages = _volumes[checkpoint.bookId]?.hasPages ?? false;
    final keepsArc = (_checkpoints ?? const []).any(
      (other) => other.parentId == checkpoint.id,
    );
    await showCheckpointDialog(
      context,
      title: context.t('browse.checkpoint_edit'),
      volume: _volumes[checkpoint.bookId],
      page: hasPages ? checkpoint.position : null,
      name: checkpoint.name,
      description: checkpoint.description,
      arcs: [
        for (final arc in _arcs)
          if (arc.id != checkpoint.id) arc,
      ],
      arcId: checkpoint.parentId,
      keepsArc: keepsArc,
      save: (fields) async {
        await widget.session.authorized(
          (api, sessionToken) => ManageApi(api).changeCheckpoint(
            sessionToken,
            checkpoint.id,
            name: fields.name,
            description: fields.description,
            parentId: fields.arcId,
            page: fields.page,
          ),
        );
        _reload();
      },
    );
  }

  /// Removes [checkpoint]; an arc only once the admin says so, its sub-arcs named.
  Future<void> _removeCheckpoint(Checkpoint checkpoint) async {
    final subArcs = [
      for (final (checkpoint: other, :sub) in storyOrder(
        _checkpoints ?? const [],
      ))
        if (sub && other.parentId == checkpoint.id) other,
    ];
    if (checkpoint.parentId == null &&
        !await confirmCheckpointRemoval(context, checkpoint, subArcs)) {
      return;
    }
    if (!mounted) {
      return;
    }
    // Taken before the wait: the screen may be gone by the time the removal fails.
    final messenger = ScaffoldMessenger.of(context);
    final catalog = CatalogScope.of(context);
    try {
      await widget.session.authorized(
        (api, sessionToken) =>
            ManageApi(api).removeCheckpoint(sessionToken, checkpoint.id),
      );
      _reload();
    } on Exception catch (error) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(catalog.text(errorTextKey(error, catalog)))),
        );
    }
  }

  /// Opens [book], at [startAt] when given, and loads the books again once it closes.
  Future<void> _read(Book book, {StartAt? startAt}) async {
    await openBook(
      context,
      widget.session,
      book,
      account: widget.account,
      downloads: widget.downloads,
      startAt: startAt,
    );
    _reload();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    // Whether the tabs show for an admin follows the account.
    listenable: widget.account,
    builder: (context, _) => _screen(context),
  );

  Widget _screen(BuildContext context) {
    final session = widget.session;
    final filtered = _readFilter != ReadFilter.all;
    final heading = context.t(booksHeadingKey(widget.library.type));
    final tabbed = _tabbed;
    final onCheckpoints = tabbed && _tabs.index == 1;
    final header = SeriesHeader(
      session: session,
      series: _details ?? widget.series,
      heading: heading,
      tabs: tabbed
          ? TabBar(
              controller: _tabs,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              tabs: [
                Tab(text: heading),
                Tab(text: context.t('browse.checkpoints')),
              ],
            )
          : null,
      scores: switch (_scores) {
        final scores? => ScoresLine(
          scores: scores,
          onChange: _scoring ? null : _changeScore,
        ),
        null => null,
      },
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
      buildEmpty: onCheckpoints,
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
          downloads: widget.downloads,
          mediaServers: widget.mediaServers,
        ),
      ],
      sidebar: LibrarySidebar(
        session: session,
        catalogs: widget.catalogs,
        account: widget.account,
        downloads: widget.downloads,
        mediaServers: widget.mediaServers,
        libraries: widget.libraries,
        current: widget.library,
      ),
      builder: (context, books) => CoverGrid(
        header: header,
        instead: onCheckpoints
            ? CheckpointList(
                checkpoints: _checkpoints ?? const [],
                volumes: _volumes,
                onOpen: (volume, checkpoint) => _read(
                  volume,
                  startAt: (
                    position: checkpoint.position,
                    total: checkpoint.total,
                  ),
                ),
                actions: widget.account.isAdmin
                    ? (
                        add: () => unawaited(_addCheckpoint()),
                        edit: (checkpoint) =>
                            unawaited(_editCheckpoint(checkpoint)),
                        remove: (checkpoint) =>
                            unawaited(_removeCheckpoint(checkpoint)),
                      )
                    : null,
              )
            : null,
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
              badge: DownloadBadge.book(
                downloads: widget.downloads,
                bookId: book.id,
              ),
              onTap: () => _read(book),
              onLongPress: () => offerBookMenu(
                cardContext,
                session,
                book,
                isAdmin: widget.account.isAdmin,
                onChanged: _reload,
                downloads: widget.downloads,
                seriesId: widget.series.id,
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

/// The top of a series' screen: its cover beside its name, [scores] and what is known about it —
/// above them in a narrow window — then [heading] over a divider, or [tabs] in their place.
class SeriesHeader extends StatelessWidget {
  const SeriesHeader({
    super.key,
    required this.session,
    required this.series,
    required this.heading,
    this.scores,
    this.tabs,
  });

  final SessionController session;
  final Series series;
  final String heading;
  final Widget? scores;

  /// Tabs that switch what shows under the header, such as its books and its checkpoints.
  final Widget? tabs;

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
        ?scores,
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
        if (tabs case final tabs?)
          tabs
        else ...[
          Semantics(
            header: true,
            child: Text(heading, style: theme.textTheme.titleMedium),
          ),
          const Divider(),
        ],
      ],
    );
  }
}

/// The users' own scores for a series: the signed-in user's as a button that changes it — or
/// gives one — through [onChange], disabled while null, and beside it every user's averaged with
/// how many scored, once anyone has. The online source's score shows apart, among the details.
class ScoresLine extends StatelessWidget {
  const ScoresLine({super.key, required this.scores, required this.onChange});

  final SeriesScores scores;
  final VoidCallback? onChange;

  @override
  Widget build(BuildContext context) {
    final mine = scores.mine;
    return Wrap(
      spacing: Spacing.medium,
      runSpacing: Spacing.small,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        OutlinedButton.icon(
          onPressed: onChange,
          icon: Icon(mine == null ? Icons.star_border : Icons.star),
          label: Text(
            mine == null
                ? context.t('browse.my_score_add')
                : context.t('browse.my_score', {'score': context.number(mine)}),
          ),
        ),
        if (scores.average case final average?)
          Text(
            '${context.t('browse.average_score', {'average': context.number(average)})} · ${context.plural('browse.score_count', scores.count)}',
          ),
      ],
    );
  }
}

/// Offers the scores 1 to 10, [current] chosen, and Remove when there is one: a record holds the
/// score picked, or null for Remove; the answer is null when the user picked nothing.
Future<({int? score})?> chooseScore(
  BuildContext context, {
  required int? current,
}) => showDialog<({int? score})>(
  context: context,
  builder: (context) => AlertDialog(
    title: Text(context.t('browse.my_score_choose')),
    content: Wrap(
      spacing: Spacing.small,
      runSpacing: Spacing.small,
      children: [
        for (var score = 1; score <= 10; score++)
          ChoiceChip(
            label: Text(context.number(score)),
            selected: score == current,
            onSelected: (_) => Navigator.pop(context, (score: score)),
          ),
      ],
    ),
    actions: [
      if (current != null)
        TextButton(
          onPressed: () => Navigator.pop(context, (score: null)),
          child: Text(context.t('browse.my_score_remove')),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.t('manage.cancel')),
      ),
    ],
  ),
);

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

/// How far into a book its [progress] lies, from 0 to 1, counting the place on screen as read;
/// null for a book finished or never opened.
double? readShare(Progress progress) => switch (progress) {
  Progress(finished: true) => null,
  Progress(place: (:final position, :final total)) => (position + 1) / total,
  _ => null,
};

/// The line under a book's name in its series: its display title, when its name is its number;
/// null otherwise.
String? _titleLine(Book book) =>
    book.volume == null && book.chapter == null ? null : book.displayTitle;
