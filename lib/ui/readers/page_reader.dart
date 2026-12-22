import 'dart:async';

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/chapter_list.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/notice.dart';
import 'package:bookserver/ui/readers/add_checkpoint_button.dart';
import 'package:bookserver/ui/readers/contents_list.dart';
import 'package:bookserver/ui/readers/double_pages_button.dart';
import 'package:bookserver/ui/readers/next_book.dart';
import 'package:bookserver/ui/readers/page_column.dart';
import 'package:bookserver/ui/readers/page_turner.dart';
import 'package:bookserver/data/progress_saver.dart';
import 'package:bookserver/ui/readers/reader_frame.dart';
import 'package:bookserver/ui/readers/reading_mode_button.dart';
import 'package:bookserver/ui/readers/spreads.dart';
import 'package:bookserver/ui/readers/zoom.dart';
import 'package:bookserver/ui/server_image.dart';
import 'package:material_ui/material_ui.dart';

/// Reads a CBZ or image-folder book in the user's mode: right to left or left to right, one page
/// a turn — two side by side where the device's preferences ask for them and the window is wider
/// than tall — or top to bottom in one scrolling column. Its contents are the chapters an admin
/// added; [account] says whether the user is one. A copy in [downloads] is read from the device.
class PageReader extends StatefulWidget {
  const PageReader({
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

  @override
  State<PageReader> createState() => _PageReaderState();
}

class _PageReaderState extends State<PageReader> {
  final _frame = GlobalKey<ReaderFrameState>();
  final _turner = GlobalKey<PageTurnerState>();
  final _column = GlobalKey<PageColumnState>();
  late final ChapterList _chapters;
  List<BookPage>? _pages;

  /// The copy on the device the pages show from; none while they come from the server.
  StoredBook? _stored;
  List<double> _shapes = const [];

  /// The pages two by two, as a book lies open, by the sizes the server listed.
  PageSpreads? _pairs;
  int? _seriesId;
  var _mode = ReadingMode.ltr;
  String? _errorKey;

  /// The page on screen: of two side by side, the one the turner counts as current.
  var _index = 0;

  /// The later page last on screen, to tell when the book's end comes on screen without a turn.
  int? _lastShown;

  /// Whether the book's last page is on screen.
  final _atEnd = ValueNotifier(false);
  ProgressSaver? _saver;

  /// The zoom step the pages show at while the book is open, and whether a pinch has left it.
  var _zoom = ZoomStep.fitPage;
  var _pinched = false;

  @override
  void initState() {
    super.initState();
    _chapters = ChapterList(session: widget.session, bookId: widget.book.id);
    unawaited(_chapters.load());
    _load();
  }

  @override
  void dispose() {
    _saver?.close();
    _chapters.dispose();
    _atEnd.dispose();
    super.dispose();
  }

  void _retry() {
    setState(() => _errorKey = null);
    _load();
  }

  Future<void> _load() async {
    try {
      final downloads = widget.downloads;
      final stored = downloads?.stored(widget.book.id);
      final (List<BookPage>, BookDetails) loaded;
      if (downloads != null && stored != null) {
        loaded = (
          stored.pages ?? const [],
          await downloads.detailsFor(widget.book.id),
        );
      } else {
        loaded = await widget.session.authorized((api, sessionToken) async {
          final browse = BrowseApi(api);
          final pages = browse.pagesOf(widget.book.id, sessionToken);
          final details = browse.book(widget.book.id, sessionToken);
          // Both asked at once. Future.wait answers once both have, with the first failure if
          // any, so a failure of the other is never left unhandled.
          await Future.wait([pages, details]);
          return (await pages, await details);
        });
      }
      final (pages, details) = loaded;
      if (mounted) {
        final opening = openingOf(
          details.progress,
          widget.startAt,
          pages.length,
        );
        setState(() {
          _pages = pages;
          _stored = stored;
          _shapes = pageShapes([for (final page in pages) page.size]);
          // Only the sizes listed: a page without one pairs as a page taller than wide, where
          // [_shapes] would give it the shape of the page before it.
          _pairs = PageSpreads.pair(
            pages.length,
            shapeOf: (index) => pages[index].size?.aspectRatio,
          );
          _seriesId = details.seriesId;
          _mode = details.mode ?? ReadingMode.ltr;
          _index = opening;
        });
        if (pages.isNotEmpty) {
          // The book's end on screen as it opens is saved once the pages show (_noteShown).
          _saver = ProgressSaver(
            session: widget.session,
            bookId: widget.book.id,
            opening: (position: opening, total: pages.length),
            restarting: details.progress.finished,
            local: widget.downloads,
          );
          widget.onShown?.call();
        }
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _errorKey = errorTextKey(error, CatalogScope.of(context)),
        );
      }
    }
  }

  void _setZoom(ZoomStep step) {
    setState(() {
      _zoom = step;
      _pinched = false;
    });
    _turner.currentState?.zoomTo(step);
  }

  /// Goes to [page], a chapter's, in the mode on screen; past the last page, to the last.
  void _goToPage(int page) {
    final count = _pages?.length ?? 0;
    if (count == 0) {
      return;
    }
    final index = page.clamp(0, count - 1);
    if (_mode == ReadingMode.continuous) {
      _column.currentState?.showPage(index);
    } else {
      _turner.currentState?.turnTo(index);
    }
  }

  @override
  Widget build(BuildContext context) {
    final count = _pages?.length ?? 0;
    final turning = count > 0 && _mode != ReadingMode.continuous;
    final spreads = turning ? spreadsShown(context, _pairs) : null;
    return ReaderFrame(
      key: _frame,
      title: widget.book.shownTitle,
      controls: [
        if (count > 0)
          ReadingModeButton(
            session: widget.session,
            seriesId: _seriesId,
            mode: _mode,
            onChanged: (mode) => setState(() => _mode = mode),
          ),
        if (count > 0)
          ContentsButton(
            rows: const [],
            chapters: ReaderChapters(
              list: _chapters,
              goTo: _goToPage,
              pageOnScreen: () => _index,
              pageCount: count,
            ),
            account: widget.account,
          ),
        if (count > 0)
          AddCheckpointButton(
            session: widget.session,
            account: widget.account,
            bookId: widget.book.id,
            seriesId: _seriesId,
            place: () => (position: _index, total: null),
          ),
        if (turning)
          ZoomButton(step: _pinched ? null : _zoom, onChanged: _setZoom),
        if (turning && pairsFit(context)) const DoublePagesButton(),
      ],
      next: switch (widget.onNext) {
        final onNext? when count > 0 => NextBookButton(
          session: widget.session,
          bookId: widget.book.id,
          atEnd: _atEnd,
          onOpen: onNext,
        ),
        _ => null,
      },
      status: count > 0
          ? Text(
              pagesShown(context, spreads: spreads, page: _index, count: count),
            )
          : null,
      body: _body(context, spreads),
    );
  }

  /// Notes whether the book's end is on screen when the later page there changes without a turn —
  /// as the book opens, as two pages pair up, as the window turns — and marks the book finished at
  /// its end.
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
    final pages = _pages;
    if (pages == null) {
      return Notice(
        text: context.t('reader.opening'),
        action: const CircularProgressIndicator(),
      );
    }
    if (pages.isEmpty) {
      return Notice(text: context.t('reader.open_failed'));
    }
    final stored = _stored;
    Widget page(BuildContext context, int index, int decodeWidth) => _Page(
      image: ResizeImage(
        stored == null
            ? ServerImage(
                widget.session,
                pagePath(widget.book.id, pages[index].number),
              )
            : FileImage(stored.pageFile(pages[index].number)),
        width: decodeWidth,
      ),
    );
    // Of two pages on screen, the later one is the place saved.
    int lastOf(int index) => spreads?.lastWith(index) ?? index;
    _noteShown(lastOf(_index), pages.length);
    // A turn shows the next page at the zoom step again.
    void pageChanged(int index) {
      final last = lastOf(index);
      _lastShown = last;
      setState(() {
        _index = index;
        _pinched = false;
      });
      _saver?.pageShown(last, pages.length);
      _atEnd.value = last == pages.length - 1;
    }

    void toggleBar() => _frame.currentState?.toggleBar();
    // Either one takes over at the page the other was on.
    if (_mode == ReadingMode.continuous) {
      return PageColumn(
        key: _column,
        sizes: [for (final page in pages) page.size],
        initialIndex: _index,
        onPageChanged: pageChanged,
        onTap: toggleBar,
        pageBuilder: page,
      );
    }
    return PageTurner(
      key: _turner,
      count: pages.length,
      initialIndex: _index,
      spreads: spreads,
      rightToLeft: _mode == ReadingMode.rtl,
      initialZoom: _zoom,
      pageShape: (index) => _shapes[index],
      onPageChanged: pageChanged,
      onTap: toggleBar,
      onPinch: () => setState(() => _pinched = true),
      pageBuilder: page,
    );
  }
}

/// One page: a spinner while it loads, the page, or why it didn't load with Try again.
class _Page extends StatefulWidget {
  const _Page({required this.image});

  final ImageProvider image;

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  // A new Image, under a new key, asks the image cache again; ResizeImage has already taken the
  // failed load out of it.
  var _attempt = 0;

  void _retry() => setState(() => _attempt++);

  @override
  Widget build(BuildContext context) {
    return Image(
      key: ValueKey(_attempt),
      image: widget.image,
      fit: BoxFit.contain,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) =>
          wasSynchronouslyLoaded || frame != null
          ? child
          : const Center(child: CircularProgressIndicator()),
      errorBuilder: (context, error, stackTrace) => Notice(
        text: context.t('reader.page_failed'),
        color: Theme.of(context).colorScheme.error,
        action: FilledButton.tonal(
          onPressed: _retry,
          child: Text(context.t('reader.retry')),
        ),
      ),
    );
  }
}
