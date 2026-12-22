import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/chapter_list.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/epub_book.dart';
import 'package:bookserver/data/epub_layout.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/epub_image.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/notice.dart';
import 'package:bookserver/ui/preferences_scope.dart';
import 'package:bookserver/ui/readers/add_checkpoint_button.dart';
import 'package:bookserver/ui/readers/anchored_list.dart';
import 'package:bookserver/ui/readers/book_fonts.dart';
import 'package:bookserver/ui/readers/contents_list.dart';
import 'package:bookserver/ui/readers/double_pages_button.dart';
import 'package:bookserver/ui/readers/fixed_layout_page.dart';
import 'package:bookserver/ui/readers/next_book.dart';
import 'package:bookserver/ui/readers/page_turner.dart';
import 'package:bookserver/data/progress_saver.dart';
import 'package:bookserver/ui/readers/reader_frame.dart';
import 'package:bookserver/ui/readers/spreads.dart';
import 'package:bookserver/ui/readers/zoom.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:csslib/visitor.dart' as css;
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:html/dom.dart' as dom;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

/// Reads an EPUB: downloads it through the session — or opens its copy in [downloads] — then shows
/// its chapters one after the other. A fixed-layout book's contents hold the chapters an admin
/// added too; [account] says whether the user is one.
class EpubReader extends StatefulWidget {
  const EpubReader({
    super.key,
    required this.session,
    required this.book,
    this.account,
    this.downloads,
    this.onNext,
    this.startAt,
    this.onShown,
  });

  final SessionController session;
  final Book book;
  final AccountController? account;
  final DownloadsController? downloads;

  /// Opens the next book of the series, offered at the book's end; without it, none is offered.
  final ValueChanged<Book>? onNext;

  /// Where the book opens in place of the user's own place, such as a checkpoint's; null opens it
  /// there.
  final StartAt? startAt;

  /// Called once the book is on screen.
  final VoidCallback? onShown;

  /// Loads a flowing book's fonts in place of Flutter's `FontLoader`.
  @visibleForTesting
  static FontLoad? loadFontForTests;

  @override
  State<EpubReader> createState() => _EpubReaderState();
}

class _EpubReaderState extends State<EpubReader> {
  final _frame = GlobalKey<ReaderFrameState>();
  final _turner = GlobalKey<PageTurnerState>();
  final _list = GlobalKey<AnchoredListState>();
  late final ChapterList _chapters;

  /// The download this reader made, which it deletes as it closes; never a copy in
  /// [EpubReader.downloads].
  File? _file;
  EpubBook? _epub;
  List<_Block> _blocks = const [];

  /// The book's series, as its own answer has it; null for a book in none, and while it is unknown.
  int? _seriesId;

  /// For each chapter of a flowing book, the index of its first block, and the block each anchor
  /// in it lands on, counted from that first block.
  List<int> _chapterStarts = const [];
  List<Map<String, int>> _anchors = const [];

  /// A flowing book's fonts, and the families among them it brings.
  BookFonts? _fonts;
  Set<String> _families = const {};

  /// For each block of a flowing book, the printed page its top is on — the last one marked before
  /// it; none for a book without page marks.
  List<String?> _printedPages = const [];

  /// The printed page at the top of the screen, as the book labels it.
  final _printedPage = ValueNotifier<String?>(null);

  FixedLayoutBook? _fixedLayout;

  /// Each fixed-layout page's shape as its viewport gives it, read as the book opens; null for a
  /// page that gives none there.
  List<double?> _shapes = const [];

  /// The fixed-layout pages two by two, as the book declares them or as a book lies open; none
  /// for a book that asks for its pages one at a time.
  PageSpreads? _pairs;
  String? _errorKey;
  double? _received;

  /// The fixed-layout page on screen: of two side by side, the one the turner counts as current.
  var _page = 0;

  /// The later fixed-layout page last on screen, to tell when the book's end comes on screen
  /// without a turn.
  int? _lastShown;

  /// The block a flowing book opens at.
  var _openingBlock = 0;

  /// Whether the book's end is on screen: a fixed-layout book's last page, the bottom of a flowing
  /// one.
  final _atEnd = ValueNotifier(false);
  ProgressSaver? _saver;

  /// The zoom step fixed-layout pages show at while the book is open, and whether a pinch has
  /// left it.
  var _zoom = ZoomStep.fitPage;
  var _pinched = false;

  @override
  void initState() {
    super.initState();
    _chapters = ChapterList(session: widget.session, bookId: widget.book.id);
    _open();
  }

  @override
  void dispose() {
    _saver?.close();
    _chapters.dispose();
    _printedPage.dispose();
    _atEnd.dispose();
    _epub?.close();
    if (_file case final file?) {
      unawaited(_delete(file));
    }
    super.dispose();
  }

  void _retry() {
    setState(() {
      _errorKey = null;
      _received = null;
    });
    _open();
  }

  Future<void> _open() async {
    // Asked while the file downloads.
    final asking = _progress();
    try {
      final File file;
      if (widget.downloads?.stored(widget.book.id) case final stored?) {
        file = stored.file;
      } else {
        final download = _file ??= await _freshFile(widget.book.id);
        await widget.session.authorized(
          (api, sessionToken) => api.download(
            bookFilePath(widget.book.id),
            download,
            bearer: sessionToken,
            onProgress: _showProgress,
          ),
        );
        if (!mounted) {
          await _delete(download);
          return;
        }
        file = download;
      }
      final path = file.path;
      final EpubBook epub;
      try {
        epub = EpubBook.open(file);
      } on FormatException {
        setState(() => _errorKey = 'reader.open_failed');
        return;
      }
      final progress = await asking;
      if (epub.isFixedLayout) {
        // Beside the pages being measured; the book never waits for them.
        unawaited(_chapters.load());
        final fixedLayout = FixedLayoutBook(epub, widget.book.id);
        final count = epub.chapters.length;
        final opening = openingOf(progress, widget.startAt, count);
        // The opening page right away, and every page's size to pair them by, while "Opening the
        // book…" still shows.
        await fixedLayout.prepare(opening);
        final shapes = [
          for (var index = 0; index < count; index++)
            FixedPage.viewportOf(epub, index)?.aspectRatio,
        ];
        if (!mounted) {
          epub.close();
          return;
        }
        setState(() {
          _epub = epub;
          _fixedLayout = fixedLayout;
          _page = opening;
          _shapes = shapes;
          _pairs = epub.singlePagesOnly
              ? null
              : PageSpreads.pair(
                  count,
                  shapeOf: (index) => shapes[index],
                  sides: epub.pageSides,
                  rightToLeft: epub.isRightToLeft,
                );
        });
        // The book's end on screen as it opens is saved once its pages show (_noteShown).
        _startSaving(progress, opening, count);
        return;
      }
      final split = await _splitInBackground(path);
      // Before the first block builds, so no block grows once a font arrives.
      final fonts = BookFonts(
        epub,
        widget.book.id,
        loadFont: EpubReader.loadFontForTests,
      );
      await fonts.load(split.fonts);
      if (!mounted) {
        epub.close();
        return;
      }
      final blocks = split.blocks;
      final opening = openingOf(progress, widget.startAt, blocks.length);
      setState(() {
        _epub = epub;
        _blocks = blocks;
        _chapterStarts = split.chapterStarts;
        _anchors = split.anchors;
        _openingBlock = opening;
        _fonts = fonts;
        _families = split.fonts.keys.toSet();
        _printedPages = _carriedOver([
          for (final block in blocks) block.layout.page,
        ]);
      });
      _printedPage.value = blocks.isEmpty ? null : _printedPages[opening];
      _startSaving(progress, opening, blocks.length);
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _errorKey = errorTextKey(error, CatalogScope.of(context)),
        );
      }
    }
  }

  /// The signed-in user's progress in the book, keeping the book's series in [_seriesId]; none
  /// when it can't be had, which opens the book at its start.
  Future<Progress> _progress() async {
    try {
      final details =
          await (widget.downloads?.detailsFor(widget.book.id) ??
              widget.session.authorized(
                (api, sessionToken) =>
                    BrowseApi(api).book(widget.book.id, sessionToken),
              ));
      _seriesId = details.seriesId;
      return details.progress;
    } on Exception {
      return Progress.none;
    }
  }

  /// Saves the place from now on, the book having opened at [opening] of [count].
  void _startSaving(Progress progress, int opening, int count) {
    if (count < 1) {
      return;
    }
    _saver?.close();
    _saver = ProgressSaver(
      session: widget.session,
      bookId: widget.book.id,
      opening: (position: opening, total: count),
      restarting: progress.finished,
      local: widget.downloads,
    );
    widget.onShown?.call();
  }

  /// Saves where a flowing book rests: the block at the top, and its end once nothing is left
  /// below.
  void _scrolled(ScrollMetrics metrics) =>
      _saveTop(atEnd: metrics.extentAfter < 1);

  /// Saves the block at the top, [atEnd] as the book's end — the end's button following it — and
  /// shows its printed page, once the coming frame is laid out: a scroll ends, and a jump is asked
  /// for, before the blocks have moved.
  void _saveTop({bool atEnd = false}) {
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        final top = mounted ? _list.currentState?.topItem : null;
        if (top == null) {
          return;
        }
        _printedPage.value = top < _printedPages.length
            ? _printedPages[top]
            : null;
        if (atEnd) {
          _saver?.ended(top, _blocks.length);
        } else {
          _saver?.moved(top, _blocks.length);
        }
        _atEnd.value = atEnd;
      })
      ..scheduleFrame();
  }

  void _showProgress(int received, int? total) {
    if (mounted && total != null && total > 0) {
      setState(() => _received = received / total);
    }
  }

  void _toggleBar() => _frame.currentState?.toggleBar();

  void _setZoom(ZoomStep step) {
    setState(() {
      _zoom = step;
      _pinched = false;
    });
    _turner.currentState?.zoomTo(step);
  }

  /// Goes to [anchor] in [file], the place a contents entry or a link names: in a flowing book the
  /// block it lands on, else the file's first block, at the top of the screen; in a fixed-layout
  /// book the page made from [file].
  void _goTo(String file, String? anchor) {
    final chapter = _epub?.chapters.indexOf(file) ?? -1;
    if (chapter < 0) {
      return;
    }
    if (_fixedLayout != null) {
      _turner.currentState?.turnTo(chapter);
      return;
    }
    final inChapter = anchor == null ? null : _anchors[chapter][anchor];
    _list.currentState?.showItem(
      math.min(_chapterStarts[chapter] + (inChapter ?? 0), _blocks.length - 1),
    );
    _saveTop();
  }

  /// Follows a link in a flowing book's text, written as [url]: to its place when that is in the
  /// book. Taken either way: a link out of the book opens nothing.
  bool _follow(String url) {
    final link = Uri.tryParse(url);
    if (link != null &&
        link.scheme == _scheme &&
        !link.hasAuthority &&
        link.path.startsWith('/')) {
      _goTo(
        Uri.decodeComponent(link.path.substring(1)),
        link.fragment.isEmpty ? null : Uri.decodeComponent(link.fragment),
      );
    }
    return true;
  }

  /// The book's contents, each entry going to its place; an entry whose file isn't in the reading
  /// order goes nowhere.
  List<ContentsRow> _contents(EpubBook epub) => contentsRows(
    epub.toc,
    titleOf: (entry) => entry.title,
    childrenOf: (entry) => entry.children,
    goOf: (entry) => switch (entry.file) {
      final file? when epub.chapters.contains(file) => () => _goTo(
        file,
        entry.anchor,
      ),
      _ => null,
    },
    // A fixed-layout book's pages are its chapters.
    pageOf: (entry) => switch (entry.file) {
      final file? when _fixedLayout != null => switch (epub.chapters.indexOf(
        file,
      )) {
        < 0 => null,
        final page => page,
      },
      _ => null,
    },
  );

  /// Goes to a fixed-layout page — a chapter's; past the last page, to the last.
  void _goToPage(int page) {
    final count = _epub?.chapters.length ?? 0;
    if (count > 0) {
      _turner.currentState?.turnTo(page.clamp(0, count - 1));
    }
  }

  /// Shows a flowing book in its own style, or the app's plain one unless [on], the block at the
  /// top staying there.
  void _setBookStyle(PreferencesController preferences, bool on) {
    final top = _list.currentState?.topItem;
    unawaited(preferences.setBookStyle(on));
    if (top != null) {
      _list.currentState?.showItem(top);
      _saveTop();
    }
  }

  /// Makes a flowing book's text [by] percent larger, the block at the top staying there.
  void _changeFont(PreferencesController preferences, int by) {
    // Taken while the screen still shows the text at its old size.
    final top = _list.currentState?.topItem;
    unawaited(
      preferences.setFontPercent(preferences.preferences.fontPercent + by),
    );
    if (top != null) {
      _list.currentState?.showItem(top);
      _saveTop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final epub = _epub;
    final preferences = PreferencesScope.of(context);
    final fontPercent = preferences.preferences.fontPercent;
    final flowing = epub != null && _fixedLayout == null && _errorKey == null;
    final fixed = epub != null && _fixedLayout != null && _errorKey == null;
    final spreads = fixed ? spreadsShown(context, _pairs) : null;
    final count = epub?.chapters.length ?? 0;
    final contents = epub == null || _errorKey != null
        ? const <ContentsRow>[]
        : _contents(epub);
    return ReaderFrame(
      key: _frame,
      title: widget.book.shownTitle,
      controls: [
        if (epub != null && _errorKey == null)
          ContentsButton(
            rows: contents,
            // A flowing book has no pages to add a chapter to.
            chapters: fixed
                ? ReaderChapters(
                    list: _chapters,
                    goTo: _goToPage,
                    pageOnScreen: () => _page,
                    pageCount: count,
                  )
                : null,
            account: widget.account,
          ),
        if (flowing || fixed)
          AddCheckpointButton(
            session: widget.session,
            account: widget.account,
            bookId: widget.book.id,
            seriesId: _seriesId,
            place: () => fixed
                ? (position: _page, total: null)
                : (
                    position: _list.currentState?.topItem ?? _openingBlock,
                    total: _blocks.length,
                  ),
          ),
        if (fixed)
          ZoomButton(step: _pinched ? null : _zoom, onChanged: _setZoom),
        if (fixed && _pairs != null && pairsFit(context))
          const DoublePagesButton(),
        if (flowing)
          _BookStyleButton(
            on: preferences.preferences.bookStyle,
            onChanged: (on) => _setBookStyle(preferences, on),
          ),
        if (flowing)
          _FontSize(
            percent: fontPercent,
            onSmaller: fontPercent > Preferences.smallestFont
                ? () => _changeFont(preferences, -Preferences.fontStep)
                : null,
            onLarger: fontPercent < Preferences.largestFont
                ? () => _changeFont(preferences, Preferences.fontStep)
                : null,
          ),
      ],
      next: switch (widget.onNext) {
        final onNext? when flowing || fixed => NextBookButton(
          session: widget.session,
          bookId: widget.book.id,
          atEnd: _atEnd,
          onOpen: onNext,
        ),
        _ => null,
      },
      status: fixed
          ? Text(
              pagesShown(context, spreads: spreads, page: _page, count: count),
            )
          : null,
      body: _body(context, spreads),
    );
  }

  /// Notes whether the book's end is on screen when the later fixed-layout page there changes
  /// without a turn — as the book opens, as two pages pair up, as the window turns — and marks the
  /// book finished at its end.
  void _noteShown(int last, int count) {
    if (last == _lastShown) {
      return;
    }
    _lastShown = last;
    // After the frame: a build must not start a save's request, nor rebuild the end's button.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      final atEnd = last == count - 1;
      if (atEnd) {
        _saver?.ended(last, count);
      }
      _atEnd.value = atEnd;
    });
  }

  Widget _body(BuildContext context, PageSpreads? spreads) {
    if (_errorKey case final errorKey?) {
      return Notice(
        text: context.t(errorKey),
        color: Theme.of(context).colorScheme.error,
        action: FilledButton.tonal(
          onPressed: _retry,
          child: Text(context.t('reader.retry')),
        ),
      );
    }
    final epub = _epub;
    if (epub == null) {
      return Notice(
        text: context.t('reader.opening'),
        action: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: Widths.form),
          child: LinearProgressIndicator(value: _received),
        ),
      );
    }
    if (_fixedLayout case final fixedLayout?) {
      final count = epub.chapters.length;
      // Of two pages on screen, the later one is the place saved.
      _noteShown(spreads?.lastWith(_page) ?? _page, count);
      return PageTurner(
        key: _turner,
        count: count,
        initialIndex: _page,
        spreads: spreads,
        rightToLeft: epub.isRightToLeft,
        initialZoom: _zoom,
        // A page without a viewport takes its parsed size, else the first page's, as nearly
        // every book's pages share one.
        pageShape: (index) =>
            _shapes[index] ??
            (fixedLayout.prepared(index) ?? fixedLayout.prepared(0))
                ?.size
                .aspectRatio,
        onPageChanged: (index) {
          final last = spreads?.lastWith(index) ?? index;
          _lastShown = last;
          setState(() {
            _page = index;
            _pinched = false;
          });
          _saver?.pageShown(last, count);
          _atEnd.value = last == count - 1;
        },
        onPinch: () => setState(() => _pinched = true),
        onTap: _toggleBar,
        pageBuilder: (context, index, decodeWidth) => FixedLayoutPage(
          key: ValueKey(index),
          book: fixedLayout,
          index: index,
          decodeWidth: decodeWidth,
        ),
      );
    }
    return NotificationListener<ScrollEndNotification>(
      onNotification: (notification) {
        // Only the list's own scrolling: a wide table in a block scrolls on its own.
        if (notification.depth == 0) {
          _scrolled(notification.metrics);
        }
        return false;
      },
      child: GestureDetector(
        onTap: _toggleBar,
        child: _Blocks(
          listKey: _list,
          book: epub,
          blocks: _blocks,
          initialBlock: _openingBlock,
          fontPercent: PreferencesScope.of(context).preferences.fontPercent,
          bookStyle: PreferencesScope.of(context).preferences.bookStyle,
          fontName: switch (_fonts) {
            final fonts? => (
              family,
            ) => _families.contains(family) ? fonts.nameOf(family) : null,
            null => (_) => null,
          },
          onLink: _follow,
        ),
      ),
    );
  }
}

/// The flowing reader's text size control: smaller, the size in percent, larger. A button without
/// its callback is off, as at the smallest and the largest size.
class _FontSize extends StatelessWidget {
  const _FontSize({
    required this.percent,
    required this.onSmaller,
    required this.onLarger,
  });

  final int percent;
  final VoidCallback? onSmaller;
  final VoidCallback? onLarger;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          icon: const Icon(Icons.text_decrease),
          tooltip: context.t('reader.font_smaller'),
          onPressed: onSmaller,
        ),
        Text(context.t('reader.percent', {'percent': percent})),
        IconButton(
          icon: const Icon(Icons.text_increase),
          tooltip: context.t('reader.font_larger'),
          onPressed: onLarger,
        ),
      ],
    );
  }
}

/// A block of a chapter — a paragraph, a heading, a list, a box — as HTML, how many characters of
/// text it holds, and how it sits among the others.
typedef _Block = ({
  int chapter,
  String html,
  bool startsChapter,
  int textLength,
  BlockLayout layout,
});

/// A flowing book as [_splitBook] makes it.
typedef _SplitBook = ({
  List<_Block> blocks,
  List<int> chapterStarts,
  List<Map<String, int>> anchors,
  Map<String, List<String>> fonts,
  int? lastPage,
});

/// [_splitBook] in a background isolate, as a big book's styles take a while.
// A function of its own: a closure made inside the reader would take the reader's state along,
// which can't be sent to another isolate.
Future<_SplitBook> _splitInBackground(String path) =>
    Isolate.run(() => _splitBook(path));

/// Opens the EPUB at [path] and splits each chapter into blocks, every element carrying what the
/// book's stylesheets give it.
_SplitBook _splitBook(String path) {
  final epub = EpubBook.open(File(path));
  try {
    final styles = BookStyles(epub);
    final blocks = <_Block>[];
    final chapterStarts = <int>[];
    final anchors = <Map<String, int>>[];
    int? lastPage;
    for (var chapter = 0; chapter < epub.chapters.length; chapter++) {
      final made = epub.chapter(chapter, styler: styles);
      chapterStarts.add(blocks.length);
      anchors.add(made.anchors);
      for (final (index, html) in made.blocks.indexed) {
        blocks.add((
          chapter: chapter,
          html: html,
          startsChapter: index == 0,
          textLength: _textOf(html).length,
          layout: made.layouts[index],
        ));
      }
      if (made.lastPage case final page?) {
        lastPage = lastPage == null ? page : math.max(lastPage, page);
      }
    }
    return (
      blocks: blocks,
      chapterStarts: chapterStarts,
      anchors: anchors,
      fonts: styles.fonts,
      lastPage: lastPage,
    );
  } finally {
    epub.close();
  }
}

/// [pages] with each gap filled by the page before it: a block a chapter starts with before its
/// first mark is still on the last page the chapter before it marked.
List<String?> _carriedOver(List<String?> pages) {
  String? last;
  return [for (final page in pages) last = page ?? last];
}

/// The flowing reader's switch between the book's own style and the app's plain one, kept on the
/// device.
class _BookStyleButton extends StatelessWidget {
  const _BookStyleButton({required this.on, required this.onChanged});

  final bool on;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      isSelected: on,
      icon: const Icon(Icons.format_paint_outlined),
      selectedIcon: const Icon(Icons.format_paint),
      tooltip: context.t(on ? 'reader.plain_style' : 'reader.book_style'),
      onPressed: () => onChanged(!on),
    );
  }
}

/// A book's blocks, chapter after chapter, in a column that keeps lines easy to follow, their text
/// at [fontPercent] of its normal size, in the book's own style while [bookStyle] says so;
/// [initialBlock] at the top when it opens.
class _Blocks extends StatelessWidget {
  const _Blocks({
    required this.listKey,
    required this.book,
    required this.blocks,
    required this.initialBlock,
    required this.fontPercent,
    required this.bookStyle,
    required this.fontName,
    required this.onLink,
  });

  final GlobalKey<AnchoredListState> listKey;
  final EpubBook book;
  final List<_Block> blocks;
  final int initialBlock;
  final int fontPercent;
  final bool bookStyle;

  /// The name a font family the book brings is loaded under; null for one it doesn't bring.
  final String? Function(String family) fontName;

  /// Called with a link's address, resolved against its chapter, when it's tapped.
  final bool Function(String url) onLink;

  @override
  Widget build(BuildContext context) {
    final imageWidth = (Widths.reading * MediaQuery.devicePixelRatioOf(context))
        .round();
    final normal = Theme.of(context).textTheme.bodyLarge!;
    // The blocks, the gaps between them and the guess at their heights all go by this style.
    final textStyle = normal.copyWith(
      fontSize: normal.fontSize! * fontPercent / 100,
    );
    // An em as the text shows it, the system's text size included.
    final em = MediaQuery.textScalerOf(context).scale(textStyle.fontSize!);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final link = _css(Theme.of(context).colorScheme.primary);
    return LayoutBuilder(
      builder: (context, constraints) => AnchoredList(
        key: listKey,
        count: blocks.length,
        initialItem: initialBlock,
        guessedHeights: _guessedHeights(
          context,
          textStyle,
          em,
          math.min(constraints.maxWidth, Widths.reading) - 2 * Spacing.large,
        ),
        // One item per block, each built in the frame it appears: an item that grows once it's
        // placed above the screen pushes down the text being read.
        itemBuilder: (context, index) => Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: Widths.reading),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                Spacing.large,
                _gapAbove(index, em),
                Spacing.large,
                _gapBelow(index),
              ),
              child: HtmlWidget(
                blocks[index].html,
                buildAsync: false,
                baseUrl: Uri(
                  scheme: _scheme,
                  path: '/${book.chapters[blocks[index].chapter]}',
                ),
                customStylesBuilder: (element) => _stylesOf(
                  element,
                  bookStyle: bookStyle,
                  dark: dark,
                  link: link,
                  fontName: fontName,
                ),
                rebuildTriggers: [bookStyle, dark, link],
                factoryBuilder: () => _BookFactory(book, imageWidth, em),
                onTapUrl: onLink,
                textStyle: textStyle,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The room above block [index], [em] an em of the text on screen: the larger of the book's
  /// margins below the block before it and above this one — at least a chapter's gap where one
  /// starts, none above a block the book hides. In the plain style, 1 em, as `HtmlWidget` puts
  /// between two paragraphs, as it leaves out the margins at its edges.
  double _gapAbove(int index, double em) {
    if (index == 0) {
      return Spacing.large;
    }
    final block = blocks[index];
    if (!bookStyle) {
      return block.startsChapter ? Spacing.large * 2 : em;
    }
    if (block.layout.hidden) {
      return 0;
    }
    final before = blocks[index - 1].layout;
    final margin =
        math.max(
          before.hidden ? 0.0 : before.marginBottom,
          block.layout.marginTop,
        ) *
        em;
    return block.startsChapter ? math.max(Spacing.large * 2, margin) : margin;
  }

  double _gapBelow(int index) => index == blocks.length - 1 ? Spacing.large : 0;

  /// For each block, a guess at how tall it is: so many lines, with as many characters to a line
  /// as the book's own text makes when wrapped to [textWidth] in [textStyle] at the block's size —
  /// lines break between words, so none is filled to the end — and the gaps as [_gapAbove] leaves
  /// them.
  List<double> _guessedHeights(
    BuildContext context,
    TextStyle textStyle,
    double em,
    double textWidth,
  ) {
    final sample = [for (final block in blocks.take(100)) _textOf(block.html)]
        .join(' ')
        .trim();
    final text = sample.isEmpty
        ? ' '
        : sample.substring(0, math.min(sample.length, 2000));
    final direction = Directionality.of(context);
    final scaler = MediaQuery.textScalerOf(context);

    /// The sample's characters to a line and a line's height, at [size] times the text's size.
    ({double perLine, double lineHeight}) linesAt(double size) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: textStyle.copyWith(fontSize: textStyle.fontSize! * size),
        ),
        textDirection: direction,
        textScaler: scaler,
      )..layout(maxWidth: textWidth);
      final count = painter.computeLineMetrics().length;
      final lines = (
        perLine: text.length / count,
        lineHeight: painter.height / count,
      );
      painter.dispose();
      return lines;
    }

    final measured = <double, ({double perLine, double lineHeight})>{};
    double heightOf(_Block block) {
      if (bookStyle && block.layout.hidden) {
        return 0;
      }
      final size = bookStyle ? block.layout.sizeFactor : 1.0;
      final lines = measured.putIfAbsent(size, () => linesAt(size));
      return math.max(1, (block.textLength / lines.perLine).ceil()) *
          lines.lineHeight;
    }

    return [
      for (var index = 0; index < blocks.length; index++)
        _gapAbove(index, em) + heightOf(blocks[index]) + _gapBelow(index),
    ];
  }
}

/// A block's text, its tags left out and its white space one space.
String _textOf(String html) =>
    html.replaceAll(_tag, '').replaceAll(_whiteSpace, ' ');

final _tag = RegExp('<[^>]*>');
final _whiteSpace = RegExp(r'\s+');

/// The styles [element] is shown in. While [bookStyle] says so, what the book's stylesheets give
/// it, as its `data-book-style` carries them, for a page that is [dark] or light: on a dark one the
/// book's text colours and backgrounds give way to the app's; a font the book brings is named as it
/// was loaded ([fontName]). A link takes the app's [link] colour either way.
Map<String, String> _stylesOf(
  dom.Element element, {
  required bool bookStyle,
  required bool dark,
  required String link,
  required String? Function(String family) fontName,
}) {
  final written = bookStyle ? element.attributes['data-book-style'] : null;
  final styles = <String, String>{};
  for (final declaration in written?.split(';') ?? const <String>[]) {
    final colon = declaration.indexOf(':');
    if (colon < 0) {
      continue;
    }
    final property = declaration.substring(0, colon).trim();
    final value = declaration.substring(colon + 1).trim();
    final dropped = switch (property) {
      'color' => dark || element.localName == 'a',
      'background-color' => dark,
      _ => false,
    };
    if (!dropped && value.isNotEmpty) {
      styles[property] = property == 'font-family'
          ? _loadedFamilies(value, fontName)
          : value;
    }
  }
  // fwfh colours a link from Flutter's own Material theme, which an app on material_ui never sets.
  if (element.localName == 'a' && element.attributes.containsKey('href')) {
    styles['color'] = link;
  }
  return styles;
}

/// [color] as CSS writes it.
String _css(Color color) =>
    '#${(color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

/// The font families of a `font-family` [value], each the book brings named as it was loaded,
/// quoted, so the text shows in the book's own font.
String _loadedFamilies(
  String value,
  String? Function(String family) fontName,
) => [
  for (final family in value.split(','))
    switch (fontName(_unquoted(family.trim()))) {
      final loaded? => '"$loaded"',
      null => family.trim(),
    },
].join(', ');

String _unquoted(String family) =>
    family.length >= 2 &&
        (family.startsWith('"') && family.endsWith('"') ||
            family.startsWith("'") && family.endsWith("'"))
    ? family.substring(1, family.length - 1)
    : family;

/// Gives an `<img>` its picture from the book's own archive, and any other picture none, with its
/// `title` in the app's tooltip; and draws a first line's `text-indent`, which `HtmlWidget` leaves
/// out, in parts of [_rem], the text's base size on screen.
class _BookFactory extends WidgetFactory {
  _BookFactory(this._book, this._width, this._rem);

  final EpubBook _book;
  final int _width;
  final double _rem;

  @override
  void parseStyle(BuildTree tree, css.Declaration style) {
    if (style.property != 'text-indent') {
      super.parseStyle(tree, style);
      return;
    }
    final expression = style.expression;
    final term = expression is css.Expressions
        ? expression.expressions.singleOrNull
        : null;
    if (term is! css.RemTerm) {
      return;
    }
    final width = (term.value as num).toDouble() * _rem;
    if (width > 0) {
      tree.register(
        BuildOp.v2(
          debugLabel: 'text-indent',
          onParsed: (tree) {
            tree.prepend(WidgetBit.inline(tree, SizedBox(width: width)));
            return tree;
          },
        ),
      );
    }
  }

  // fwfh's own tooltip is Flutter's Material one, styled by a theme an app on material_ui never sets.
  @override
  Widget? buildTooltip(BuildTree tree, Widget child, String message) =>
      Tooltip(message: message, child: child);

  @override
  ImageProvider? imageProviderFromNetwork(String url) {
    final uri = Uri.tryParse(url);
    // A picture from anywhere else would make the app load it from the internet.
    if (uri == null || uri.scheme != _scheme || uri.hasAuthority) {
      return null;
    }
    return ResizeImage(
      EpubImage(_book, Uri.decodeComponent(uri.path.substring(1))),
      width: _width,
      allowUpscaling: false,
    );
  }

  // fwfh would show the app's own assets and the device's files by the path a book names.
  @override
  ImageProvider? imageProviderFromAsset(String url) => null;

  @override
  ImageProvider? imageProviderFromFileUri(String url) => null;
}

/// The scheme of a chapter's base address, which turns a relative `src` into a path in the book.
const _scheme = 'epub';

Future<File> _freshFile(int bookId) async {
  final folder = await getTemporaryDirectory();
  // A name of its own per opening: a reader of the same book closing just now deletes only its file.
  return File(
    '${folder.path}${Platform.pathSeparator}'
    'book-$bookId-${DateTime.now().microsecondsSinceEpoch}.epub',
  );
}

Future<void> _delete(File file) async {
  try {
    await file.delete();
  } on FileSystemException {
    // It was never written, or is gone already.
  }
}
