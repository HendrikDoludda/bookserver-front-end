import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/annotation_list.dart';
import 'package:bookserver/data/annotations_api.dart';
import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/chapter_list.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/data/session_http_client.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/notice.dart';
import 'package:bookserver/ui/readers/add_checkpoint_button.dart';
import 'package:bookserver/ui/readers/annotation_dialog.dart';
import 'package:bookserver/ui/readers/area_picker.dart';
import 'package:bookserver/ui/readers/contents_list.dart';
import 'package:bookserver/ui/readers/double_pages_button.dart';
import 'package:bookserver/ui/readers/next_book.dart';
import 'package:bookserver/data/progress_saver.dart';
import 'package:bookserver/ui/readers/pdf_marks.dart';
import 'package:bookserver/ui/readers/reader_frame.dart';
import 'package:bookserver/ui/readers/reading_mode_button.dart';
import 'package:bookserver/ui/readers/spreads.dart';
import 'package:bookserver/ui/readers/tap_zones.dart';
import 'package:bookserver/ui/readers/zoom.dart';
import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

/// Reads a PDF with pdfrx, which fetches only the parts of the file it shows, in byte ranges
/// through the session: in one column scrolled top to bottom, or one page at a time — two side by
/// side, where [pairsShown] — from left to right or right to left, as the user's mode says. Its
/// contents are the PDF's outline and the chapters an admin added; [account] says whether the user
/// is one. A copy in [downloads] is read from its file. Over the pages lie the user's own highlights,
/// made from selected text or a dragged area, each with a comment or without.
class PdfReader extends StatefulWidget {
  const PdfReader({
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
  State<PdfReader> createState() => _PdfReaderState();
}

class _PdfReaderState extends State<PdfReader> {
  /// Counts the PDF readers opened. A Next swaps one PDF's reader for the next one's in a single
  /// frame, and the closing one must not delete the block cache the next one is filling.
  static var _readersOpened = 0;

  /// This reader's place in that count.
  final _number = ++_readersOpened;

  final _frame = GlobalKey<ReaderFrameState>();
  late final ChapterList _chapters;
  late final AnnotationList _annotations;

  /// Whether a drag marks an area instead of moving the pages.
  var _markingArea = false;
  PdfDocumentRefDirect? _document;
  int? _seriesId;
  var _mode = ReadingMode.continuous;

  // One for each viewer: a viewer that closes detaches its controller, after the next one has
  // attached.
  var _viewer = PdfViewerController();

  String? _errorKey;
  int? _page;

  /// The pages on screen, as the viewer last showed them: one, or two side by side.
  PdfPageRange? _shown;

  /// Whether two pages would show side by side, were the pages turning: see [pairsShown].
  var _pairsWanted = false;

  /// The page the viewer opens at, counted from 1, as pdfrx counts: the saved one.
  var _openAt = 1;

  /// Whether the book's last page is on screen.
  final _atEnd = ValueNotifier(false);
  ProgressSaver? _saver;

  /// The PDF's own contents, once read; none while it hasn't any.
  List<PdfOutlineNode> _outline = const [];

  /// The zoom step on screen; null before one is chosen in continuous scroll, and after a pinch.
  ZoomStep? _zoom;

  /// The step chosen in the dropdown, until a pinch leaves it: another mode's viewer opens at it.
  ZoomStep? _chosenZoom;

  /// The zoom when a drag or a pinch started, to tell them apart when it ends.
  var _zoomAtStart = 1.0;

  @override
  void initState() {
    super.initState();
    _chapters = ChapterList(session: widget.session, bookId: widget.book.id);
    unawaited(_chapters.load());
    _annotations = AnnotationList(
      session: widget.session,
      bookId: widget.book.id,
    )..addListener(_annotationsChanged);
    _open();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The double-page switch and the window turning both arrive here.
    final wanted = pairsShown(context);
    if (wanted != _pairsWanted) {
      final paired = _pairs;
      _pairsWanted = wanted;
      if (_pairs != paired) {
        _newViewer();
      }
    }
  }

  /// Whether pages show two side by side: only while they turn.
  bool get _pairs => _pairsWanted && _mode != ReadingMode.continuous;

  @override
  void dispose() {
    _saver?.close();
    _chapters.dispose();
    _annotations.dispose();
    _atEnd.dispose();
    unawaited(_close(_document?.document));
    super.dispose();
  }

  void _retry() {
    setState(() => _errorKey = null);
    _open();
  }

  Future<void> _open() async {
    try {
      await pdfrxFlutterInitialize();
      final stored = widget.downloads?.stored(widget.book.id);
      _deleteBlockCache();
      final Future<PdfDocument> opening;
      if (stored != null) {
        opening = PdfDocument.openFile(
          stored.file.path,
          useProgressiveLoading: true,
        );
      } else {
        final server = switch (widget.session.stage) {
          LoggedIn(:final server) => server,
          _ => throw const SessionEndedException(),
        };
        // pdfrx takes the client for every download from this static hook.
        Pdfrx.createHttpClient = () => SessionHttpClient(widget.session);
        opening = PdfDocument.openUri(
          server.resolve(bookFilePath(widget.book.id)),
          preferRangeAccess: true,
          // Otherwise opening measures every page, which in a scan means fetching most of the file.
          useProgressiveLoading: true,
          timeout: ApiClient.defaultTimeout,
        );
      }
      final asking =
          widget.downloads?.detailsFor(widget.book.id) ??
          widget.session.authorized(
            (api, sessionToken) =>
                BrowseApi(api).book(widget.book.id, sessionToken),
          );
      try {
        // Either failure shows at once; Future.wait handles the other one's as well.
        await Future.wait([opening, asking], eagerError: true);
      } on Exception {
        // The document is no use without its mode: it is closed once it has opened.
        unawaited(opening.then(_close, onError: (Object _) {}));
        rethrow;
      }
      final document = await opening;
      final details = await asking;
      if (!mounted) {
        await _close(document);
        return;
      }
      final count = document.pages.length;
      final startAt = openingOf(details.progress, widget.startAt, count);
      setState(() {
        _document = PdfDocumentRefDirect(document, autoDispose: false);
        _seriesId = details.seriesId;
        _mode = details.mode ?? ReadingMode.continuous;
        _zoom = _startZoom(_mode);
        _openAt = startAt + 1;
      });
      if (count > 0) {
        final saver = _saver = ProgressSaver(
          session: widget.session,
          bookId: widget.book.id,
          opening: (position: startAt, total: count),
          restarting: details.progress.finished,
          local: widget.downloads,
        );
        widget.onShown?.call();
        // A book whose last page shows as it opens is at its end already.
        if (startAt == count - 1) {
          saver.ended(startAt, count);
          _atEnd.value = true;
        }
      }
      unawaited(_loadOutline(document));
      unawaited(_loadAnnotations());
    } on Exception {
      // pdfrx wraps every cause, a lost connection as much as a damaged file.
      if (mounted) {
        setState(() => _errorKey = 'reader.open_failed');
      }
    }
  }

  /// Closes [document], and with it the block cache, unless another PDF reader has opened since.
  Future<void> _close(PdfDocument? document) async {
    await document?.dispose();
    if (_number == _readersOpened) {
      _deleteBlockCache();
    }
  }

  /// Reads the PDF's outline, its own contents, once it is open.
  Future<void> _loadOutline(PdfDocument document) async {
    try {
      final outline = await document.loadOutline();
      if (mounted && identical(_document?.document, document)) {
        setState(() => _outline = outline);
      }
    } on Exception {
      // A PDF whose outline can't be read shows no contents; it reads as before.
    }
  }

  Future<void> _loadAnnotations() async {
    if (!await _annotations.load() && mounted) {
      _say(context.t('reader.annotations_failed'));
    }
  }

  void _annotationsChanged() => setState(() {});

  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  /// Highlights the text selected in the viewer, each page's part on its own; [commented], once the
  /// user has typed the comment, which the first part gets.
  Future<void> _markText(
    PdfTextSelectionDelegate selection, {
    bool commented = false,
  }) async {
    final pages = _document?.document.pages;
    final ranges = await selection.getSelectedTextRanges();
    if (!mounted || pages == null) {
      return;
    }
    final marks = [
      for (final range in ranges)
        ?markOfText(range, pages[range.pageNumber - 1]),
    ];
    if (marks.isEmpty) {
      return;
    }
    if (commented) {
      await showAnnotationDialog(
        context,
        save: (comment) => _addMarks(marks, selection, comment: comment),
      );
    } else {
      await _trySaving(() => _addMarks(marks, selection));
    }
  }

  /// Saves [marks] one after the other, taking each off the list, so that a second try after a
  /// failure adds only what is missing.
  Future<void> _addMarks(
    List<PdfMark> marks,
    PdfTextSelectionDelegate selection, {
    String? comment,
  }) async {
    var first = comment;
    while (marks.isNotEmpty) {
      final (:page, :rects) = marks.first;
      await _annotations.add(page: page, rects: rects, comment: first);
      marks.removeAt(0);
      first = null;
    }
    if (mounted) {
      await selection.clearTextSelection();
    }
  }

  /// Highlights the [area] dragged over the viewer; one that marks nothing leaves the user to drag
  /// again.
  Future<void> _markArea(Rect area) async {
    final viewer = _viewer;
    if (!viewer.isReady) {
      return;
    }
    final mark = markOfArea(
      Rect.fromPoints(
        viewer.localToDocument(area.topLeft),
        viewer.localToDocument(area.bottomRight),
      ),
      viewer.layout.pageLayouts,
      smallest: kTouchSlop / 2 / viewer.currentZoom,
    );
    if (mark == null) {
      return;
    }
    setState(() => _markingArea = false);
    await _trySaving(
      () => _annotations.add(page: mark.page, rects: mark.rects),
    );
  }

  /// Runs [save] and says why when it is refused.
  Future<void> _trySaving(Future<void> Function() save) async {
    try {
      await save();
    } on Exception catch (error) {
      if (mounted) {
        _say(context.t(errorTextKey(error, CatalogScope.of(context))));
      }
    }
  }

  /// Opens the user's highlight at [point], in the viewer's document; false when there is none.
  bool _openAnnotation(Offset point) {
    final viewer = _viewer;
    if (!viewer.isReady) {
      return false;
    }
    final annotation = annotationAt(
      point,
      _annotations.value,
      viewer.layout.pageLayouts,
      slop: 4 / viewer.currentZoom,
    );
    if (annotation == null) {
      return false;
    }
    unawaited(
      showAnnotationDialog(
        context,
        comment: annotation.comment,
        save: (comment) => _annotations.setComment(annotation, comment),
        remove: () => _annotations.remove(annotation),
      ),
    );
    return true;
  }

  void _goToDest(PdfDest dest) {
    if (_viewer.isReady) {
      unawaited(_viewer.goToDest(dest));
    }
  }

  /// Goes to [page], a chapter's, counted from 0; past the last page, to the last.
  void _goToPage(int page) {
    final viewer = _viewer;
    if (viewer.isReady) {
      unawaited(
        viewer.goToPage(pageNumber: (page + 1).clamp(1, viewer.pageCount)),
      );
    }
  }

  void _pageChanged(int? page) {
    final range = _viewer.isReady ? _viewer.currentPageRange : null;
    // The pages on screen with [page]: its pair, else that page alone. A viewer that has closed
    // may still report a page, which the new one's pages then don't hold.
    final shown = page == null
        ? null
        : range != null && range.contains(page)
        ? range
        : PdfPageRange.single(page);
    // The viewer names its first page once it has laid the pages out; only a later change is a
    // turn, and not one to the other page of a pair on screen.
    final turned = _page != null && shown != null && !shown.contains(_page!);
    setState(() {
      _page = page;
      _shown = shown ?? _shown;
    });
    if (turned) {
      _hideBar();
    }
    final count = _document?.document.pages.length ?? 0;
    if (shown != null && count > 0) {
      // Of two pages on screen, the later one is the place saved.
      _saver?.pageShown(shown.lastPageNumber - 1, count);
      _atEnd.value = shown.lastPageNumber == count;
    }
  }

  void _hideBar() => _frame.currentState?.hideBar();

  void _toggleBar() => _frame.currentState?.toggleBar();

  /// Shows [mode] in a new viewer.
  void _setMode(ReadingMode mode) {
    if (mode == _mode) {
      return;
    }
    setState(() {
      _mode = mode;
      _newViewer();
    });
  }

  /// A new viewer, for another mode or for pages pairing up or parting: it opens at the page on
  /// screen, at the step chosen, else at its mode's own start.
  void _newViewer() {
    _viewer = PdfViewerController();
    _zoom = _chosenZoom ?? _startZoom(_mode);
  }

  void _viewerReady() {
    // A viewer reports no page as it opens, so the pages it opens at are read from it: as the book
    // opens, as pages pair up or part, the book's end can come on screen without a turn.
    if (_viewer.currentPageRange case final shown?) {
      setState(() => _shown = shown);
      final count = _document?.document.pages.length ?? 0;
      final atEnd = shown.lastPageNumber == count;
      if (atEnd) {
        _saver?.ended(count - 1, count);
      }
      _atEnd.value = atEnd;
    }
    if (_chosenZoom case final step?) {
      _setZoom(step);
    }
  }

  /// The step a viewer in [mode] opens at: a paged mode fits the page; continuous scroll opens as
  /// pdfrx lays it out, at no step.
  static ZoomStep? _startZoom(ReadingMode mode) =>
      mode == ReadingMode.continuous ? null : ZoomStep.fitPage;

  void _interactionStarted() {
    _hideBar();
    if (_viewer.isReady) {
      _zoomAtStart = _viewer.currentZoom;
    }
  }

  void _interactionEnded() {
    if (_viewer.isReady &&
        (_viewer.currentZoom / _zoomAtStart - 1).abs() > 0.01) {
      setState(() => _zoom = _chosenZoom = null);
    }
  }

  /// Shows the page on screen at [step] — two side by side as one: fitted whole or to its width, or
  /// a multiple of fitted whole around the middle of the view.
  void _setZoom(ZoomStep step) {
    final viewer = _viewer;
    final page = viewer.isReady ? viewer.pageNumber : null;
    if (page == null) {
      return;
    }
    final pair = _pairs ? spreadRectOf(viewer.layout, page) : null;
    final fit = pair == null
        ? viewer.calcMatrixForFit(pageNumber: page)
        : viewer.calcMatrixForRect(pair.inflate(viewer.layout.margin));
    if (fit == null) {
      return;
    }
    setState(() => _zoom = _chosenZoom = step);
    switch (step) {
      case ZoomStep.fitPage:
        unawaited(viewer.goTo(fit));
      case ZoomStep.fitWidth:
        unawaited(
          viewer.goTo(
            pair == null
                ? viewer.calcMatrixFitWidthForPage(pageNumber: page)
                : _fitWidth(viewer, pair),
          ),
        );
      case ZoomStep.x150 || ZoomStep.x200 || ZoomStep.x300:
        unawaited(
          viewer.setZoom(viewer.centerPosition, fit.zoom * step.times!),
        );
    }
  }

  /// Turns to the next pages in reading order, or to the ones before for a negative [by]; never
  /// past either end.
  void _turn(int by) {
    final viewer = _viewer;
    final page = viewer.isReady ? viewer.pageNumber : null;
    final target = page == null
        ? null
        : turnTarget(viewer.layout, page, forward: by > 0);
    if (target != null) {
      unawaited(viewer.goToPage(pageNumber: target));
    }
  }

  @override
  Widget build(BuildContext context) {
    final document = _document;
    final opened = document != null && _errorKey == null;
    return ReaderFrame(
      key: _frame,
      title: widget.book.shownTitle,
      controls: [
        if (opened)
          ReadingModeButton(
            session: widget.session,
            seriesId: _seriesId,
            mode: _mode,
            onChanged: _setMode,
          ),
        if (document != null && _errorKey == null)
          ContentsButton(
            rows: outlineRows(_outline, _goToDest),
            chapters: ReaderChapters(
              list: _chapters,
              goTo: _goToPage,
              // pdfrx counts pages from 1.
              pageOnScreen: () =>
                  (_shown?.firstPageNumber ?? _page ?? _openAt) - 1,
              pageCount: document.document.pages.length,
            ),
            account: widget.account,
          ),
        if (opened)
          AddCheckpointButton(
            session: widget.session,
            account: widget.account,
            bookId: widget.book.id,
            seriesId: _seriesId,
            // pdfrx counts pages from 1.
            place: () => (
              position: (_shown?.firstPageNumber ?? _page ?? _openAt) - 1,
              total: null,
            ),
          ),
        if (opened)
          IconButton(
            icon: const Icon(Icons.highlight_alt),
            isSelected: _markingArea,
            tooltip: context.t('reader.annotation_area'),
            onPressed: () => setState(() => _markingArea = !_markingArea),
          ),
        if (opened) ZoomButton(step: _zoom, onChanged: _setZoom),
        if (opened && _mode != ReadingMode.continuous && pairsFit(context))
          const DoublePagesButton(),
      ],
      next: switch (widget.onNext) {
        final onNext? when opened => NextBookButton(
          session: widget.session,
          bookId: widget.book.id,
          atEnd: _atEnd,
          onOpen: onNext,
        ),
        _ => null,
      },
      status: document == null || _errorKey != null
          ? null
          : Text(_status(context, document.document.pages.length)),
      body: _body(context),
    );
  }

  /// "Page X of Y", or "Pages X–Y of Z" for two side by side.
  String _status(BuildContext context, int count) {
    final shown = _shown ?? PdfPageRange.single(_openAt);
    return pagesOf(
      context,
      first: shown.firstPageNumber - 1,
      last: shown.lastPageNumber - 1,
      count: count,
    );
  }

  Widget _body(BuildContext context) {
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
    final document = _document;
    if (document == null) {
      return Notice(
        text: context.t('reader.opening'),
        action: const CircularProgressIndicator(),
      );
    }
    final viewer = PdfViewer(
      document,
      // A mode, or pages pairing up or parting, is a new layout: its own viewer, opening at the page
      // on screen, finds that page however the pages lay before.
      key: ValueKey((_mode, _pairs)),
      controller: _viewer,
      initialPageNumber: _page ?? _openAt,
      params: pdfViewerParams(
        mode: _mode,
        pairs: _pairs,
        background: Theme.of(context).colorScheme.surfaceContainerHighest,
        onPageChanged: _pageChanged,
        onTap: _toggleBar,
        onTurn: _turn,
        onInteractionStart: _interactionStarted,
        onInteractionEnd: _interactionEnded,
        onViewerReady: _viewerReady,
        onLink: _goToDest,
        annotations: _annotations.value,
        onAnnotationAt: _openAnnotation,
        onMarkText: _markText,
        highlightLabel: context.t('reader.annotation_highlight'),
        commentLabel: context.t('reader.annotation_comment'),
      ),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        viewer,
        if (_markingArea)
          AreaPicker(onPicked: (area) => unawaited(_markArea(area))),
      ],
    );
  }
}

/// The settings of the viewer a PDF is read in [mode]: one column scrolled top to bottom, or one
/// page at a time — with [pairs], two side by side — fitted to the window, from left to right or
/// from right to left.
///
/// [onTap] is called for a single tap on the pages — in a paged mode, one in their middle third;
/// [onTurn] with 1 to turn forward in reading order or -1 to turn back, for an arrow key or a tap
/// on an outer third in a paged mode; [onInteractionStart] and [onInteractionEnd] when a drag or a
/// pinch starts and ends; [onViewerReady] once the viewer has laid out its first pages; [onLink]
/// with the place a link to one of the PDF's own pages goes to — a link out of it does nothing.
///
/// [annotations] are drawn over the pages. A tap goes to [onAnnotationAt] first, with its place in
/// the document, which answers whether it opened one there; [onMarkText] highlights the selected
/// text, from the menu on it.
PdfViewerParams pdfViewerParams({
  required ReadingMode mode,
  bool pairs = false,
  required Color background,
  required PdfPageChangedCallback onPageChanged,
  required VoidCallback onTap,
  required ValueChanged<int> onTurn,
  required VoidCallback onInteractionStart,
  required VoidCallback onInteractionEnd,
  required VoidCallback onViewerReady,
  required ValueChanged<PdfDest> onLink,
  List<BookAnnotation> annotations = const [],
  bool Function(Offset point)? onAnnotationAt,
  void Function(PdfTextSelectionDelegate selection, {bool commented})?
  onMarkText,
  String highlightLabel = '',
  String commentLabel = '',
}) {
  final paged = mode != ReadingMode.continuous;
  final paired = pairs && paged;
  final rightToLeft = mode == ReadingMode.rtl;
  // The turn that goes to the right on screen.
  final rightward = rightToLeft ? -1 : 1;
  return PdfViewerParams(
    backgroundColor: background,
    layoutStrategy: switch (mode) {
      ReadingMode.continuous => const SequentialPagesLayout(),
      _ when paired => SpreadsLayout(rightToLeft: rightToLeft),
      ReadingMode.ltr => _onePageAtATime,
      ReadingMode.rtl => const RightToLeftPagesLayout(),
    },
    pageOverlaysBuilder: (context, pageRectInViewer, page) {
      if (!page.isLoaded) {
        return [const Center(child: Text('Retrieving page info...'))];
      }
      return [];
    },
    paging: paged ? const PdfPaging() : null,
    // pdfrx guesses the page on screen from single pages that run left to right.
    calculateCurrentPageNumber: paired
        ? mostVisibleSpread
        : rightToLeft
        ? mostVisiblePage
        : null,
    // Renders, and so downloads, pages two window heights above and below the screen: three scrolled
    // smoothly on an M2 at full screen, and two pre-renders two window heights less.
    verticalCacheExtent: 2,
    // The keys work as soon as the book opens, as in the comic reader.
    keyHandlerParams: const PdfViewerKeyHandlerParams(autofocus: true),
    behaviorControlParams: const PdfViewerBehaviorControlParams(
      // Measures a page once it is about to show, not every page at open, which in a scan would
      // fetch most of the file.
      loadPageDimensionsOnDemand: true,
      // Waiting until scrolling has paused for 300 ms keeps that render and its GPU upload off every
      // scroll step.
      //partialImageLoadingDelay: Duration(milliseconds: 300),
    ),
    onPageChanged: onPageChanged,
    onInteractionStart: (_) => onInteractionStart(),
    onInteractionEnd: (_) => onInteractionEnd(),
    onViewerReady: (document, controller) => onViewerReady(),
    linkHandlerParams: PdfLinkHandlerParams(
      // Only the PDF's own links: text that reads like an address would be a link to nowhere.
      enableAutoLinkDetection: false,
      onLinkTap: (link) {
        if (link.dest case final dest?) {
          onLink(dest);
        }
      },
    ),
    pagePaintCallbacks: [
      // pdfrx counts pages from 1.
      (canvas, pageRect, page) =>
          paintAnnotations(canvas, pageRect, page.pageNumber - 1, annotations),
    ],
    customizeContextMenuItems: onMarkText == null
        ? null
        : (menu, items) {
            final selection = menu.textSelectionDelegate;
            // Not for the whole book at once: it would be a highlight for each of its pages.
            if (!selection.hasSelectedText || selection.isSelectingAllText) {
              return;
            }
            void mark({required bool commented}) {
              menu.dismissContextMenu();
              onMarkText(selection, commented: commented);
            }

            items.insertAll(0, [
              ContextMenuButtonItem(
                label: highlightLabel,
                onPressed: () => mark(commented: false),
              ),
              ContextMenuButtonItem(
                label: commentLabel,
                onPressed: () => mark(commented: true),
              ),
            ]);
          },
    // pdfrx's own arrow keys only nudge a paged view, which then snaps back.
    onKey: paged
        ? (params, key, isRealKeyPress) {
            if (key == LogicalKeyboardKey.arrowRight) {
              onTurn(rightward);
              return true;
            }
            if (key == LogicalKeyboardKey.arrowLeft) {
              onTurn(-rightward);
              return true;
            }
            return null;
          }
        : null,
    onGeneralTap: (context, controller, details) {
      if (details.type != PdfViewerGeneralTapType.tap) {
        return false;
      }
      if (onAnnotationAt?.call(details.documentPosition) ?? false) {
        return true;
      }
      final width = context.size?.width;
      if (!paged || width == null) {
        onTap();
        return true;
      }
      final dx = details.localPosition.dx;
      switch (tapZoneAt(dx, width, rightToLeft: rightToLeft)) {
        case TapZone.previous:
          onTurn(-1);
        case TapZone.next:
          onTurn(1);
        case TapZone.middle:
          onTap();
      }
      return true;
    },
  );
}

/// The rows of a PDF's [outline], each node going to its place through [go]; a node without one
/// goes nowhere.
List<ContentsRow> outlineRows(
  List<PdfOutlineNode> outline,
  ValueChanged<PdfDest> go,
) => contentsRows(
  outline,
  titleOf: (node) => node.title,
  childrenOf: (node) => node.children,
  goOf: (node) => switch (node.dest) {
    final dest? => () => go(dest),
    null => null,
  },
  // pdfrx counts pages from 1.
  pageOf: (node) => switch (node.dest) {
    final dest? => dest.pageNumber - 1,
    null => null,
  },
);

/// One page at a time from left to right, each fitted to the window.
const _onePageAtATime = SequentialPagesLayout(
  scrollDirection: Axis.horizontal,
  fitMode: PdfFitMode.fit,
);

/// One page at a time from right to left, each fitted to the window: page 1 at the right end.
@immutable
class RightToLeftPagesLayout extends PdfPageLayoutStrategy {
  const RightToLeftPagesLayout();

  @override
  PdfPageLayout resolve(PdfPageLayoutContext context) {
    final mirrored = _onePageAtATime.resolve(context);
    final width = mirrored.documentSize.width;
    final count = mirrored.pageLayouts.length;
    return _ListedSpreadsLayout(
      pageLayouts: [
        for (final page in mirrored.pageLayouts) _mirror(page, width),
      ],
      documentSize: mirrored.documentSize,
      margin: mirrored.margin,
      fitMode: mirrored.fitMode,
      primaryAxis: Axis.horizontal,
      // pdfrx turns to the spread beside the one on screen, so they are listed as they lie, left
      // to right: the last page first.
      spreads: [
        for (var page = count; page >= 1; page--) PdfPageRange.single(page),
      ],
    );
  }

  @override
  bool operator ==(Object other) => other is RightToLeftPagesLayout;

  @override
  int get hashCode => (RightToLeftPagesLayout).hashCode;
}

/// Two pages at a time side by side, as a book lies open, from left to right or, with
/// [rightToLeft], from right to left: paired by [PageSpreads.pair] over the sizes pdfrx has
/// measured, a page not yet measured counting as taller than wide. Each spread is fitted to the
/// window as one, its pages meeting at the spine, in the middle of a slot one window wide.
@immutable
class SpreadsLayout extends PdfPageLayoutStrategy {
  const SpreadsLayout({this.rightToLeft = false});

  final bool rightToLeft;

  /// The least space around a spread, as pdfrx's own layouts leave around a page.
  static const margin = 8.0;

  @override
  PdfPageLayout resolve(PdfPageLayoutContext context) {
    final view = context.viewport;
    if (view.isEmpty) {
      // pdfrx lays the pages out again once the viewer knows its size.
      return (rightToLeft ? const RightToLeftPagesLayout() : _onePageAtATime)
          .resolve(context);
    }
    final pages = context.pages;
    double shapeOf(int index) => pages[index].width / pages[index].height;
    final spreads = PageSpreads.pair(
      pages.length,
      shapeOf: (index) => pages[index].isLoaded ? shapeOf(index) : null,
    ).spreads;
    final rects = List.filled(pages.length, Rect.zero);
    for (final (slot, spread) in spreads.indexed) {
      final shown = [spread.first, ?spread.second];
      final shape = shown.fold(0.0, (sum, index) => sum + shapeOf(index));
      final height = math.min(
        view.height - margin * 2,
        (view.width - margin * 2) / shape,
      );
      final top = (view.height - height) / 2;
      var left = (slot + 0.5) * view.width - height * shape / 2;
      for (final index in shown) {
        final width = height * shapeOf(index);
        rects[index] = Rect.fromLTWH(left, top, width, height);
        left += width;
      }
    }
    final size = Size(spreads.length * view.width, view.height);
    final ranges = [
      for (final spread in spreads)
        PdfPageRange(spread.first + 1, spread.last + 1),
    ];
    return _ListedSpreadsLayout(
      pageLayouts: rightToLeft
          ? [for (final rect in rects) _mirror(rect, size.width)]
          : rects,
      documentSize: size,
      margin: margin,
      fitMode: PdfFitMode.fit,
      primaryAxis: Axis.horizontal,
      // As they lie, left to right, as for RightToLeftPagesLayout.
      spreads: rightToLeft ? ranges.reversed.toList() : ranges,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SpreadsLayout && other.rightToLeft == rightToLeft;

  @override
  int get hashCode => Object.hash(SpreadsLayout, rightToLeft);
}

/// [rect] seen in a mirror, in a document [width] wide.
Rect _mirror(Rect rect, double width) =>
    Rect.fromLTRB(width - rect.right, rect.top, width - rect.left, rect.bottom);

/// A layout whose [spreads] are listed as they lie on screen, left to right.
class _ListedSpreadsLayout extends PdfPageLayout {
  _ListedSpreadsLayout({
    required super.pageLayouts,
    required super.documentSize,
    super.margin,
    super.fitMode,
    super.primaryAxis,
    required List<PdfPageRange> super.spreads,
  });

  /// The index of each page's spread, by page number.
  late final _spreadOfPage = {
    for (final (index, spread) in spreads.indexed)
      for (final page in spread.pageNumbers) page: index,
  };

  // pdfrx's own lookup is a binary search that expects the first page first.
  @override
  int spreadIndexOf(int pageNumber) => _spreadOfPage[pageNumber] ?? -1;
}

/// pdfrx's current page while pages lie in pairs: [spreadOnScreen].
int? mostVisibleSpread(
  Rect visibleRect,
  List<Rect> pageRects,
  PdfViewerController controller,
) => spreadOnScreen(visibleRect, controller.layout);

/// The first page, in reading order, of the spread whose slot takes up the most of
/// [visibleRect]'s width — the spread pdfrx turns from — or null when none shows.
int? spreadOnScreen(Rect visibleRect, PdfPageLayout layout) {
  int? first;
  var widest = 0.0;
  for (final (index, slot) in layout.spreadSlots.indexed) {
    final shown =
        math.min(slot.right, visibleRect.right) -
        math.max(slot.left, visibleRect.left);
    if (shown > widest) {
      first = layout.spreads[index].firstPageNumber;
      widest = shown;
    }
  }
  return first;
}

/// The page a turn goes to from the spread that holds [page]: the first page of the next spread in
/// reading order, or of the one before unless [forward]; null past either end.
int? turnTarget(PdfPageLayout layout, int page, {required bool forward}) {
  final index = layout.spreadIndexOf(page);
  if (index < 0) {
    return null;
  }
  final spread = layout.spreads[index];
  final next = layout.spreadIndexOf(
    forward ? spread.lastPageNumber + 1 : spread.firstPageNumber - 1,
  );
  return next < 0 ? null : layout.spreads[next].firstPageNumber;
}

/// The pages of the spread that holds [page], as one rect; null for a page outside [layout].
Rect? spreadRectOf(PdfPageLayout layout, int page) {
  final index = layout.spreadIndexOf(page);
  return index < 0 ? null : layout.spreadBounds[index];
}

/// pdfrx's fit width for a page, for any [rect] of its layout: as wide as the view less the
/// layout's margins, its top at the top.
Matrix4 _fitWidth(PdfViewerController viewer, Rect rect) {
  final margin = viewer.layout.margin;
  final zoom = (viewer.viewSize.width - margin * 2) / rect.width;
  return viewer.calcMatrixFor(
    rect.topCenter.translate(0, (viewer.viewSize.height / 2 - margin) / zoom),
    zoom: zoom,
  );
}

/// The page that takes up the most of [visibleRect]'s width, or null when none shows.
int? mostVisiblePage(
  Rect visibleRect,
  List<Rect> pageRects,
  PdfViewerController controller,
) {
  int? best;
  var widest = 0.0;
  for (final (index, page) in pageRects.indexed) {
    final shown =
        math.min(page.right, visibleRect.right) -
        math.max(page.left, visibleRect.left);
    if (shown > widest) {
      best = index + 1;
      widest = shown;
    }
  }
  return best;
}

/// Deletes the blocks pdfrx has downloaded; nothing else uses its `pdfrx.cache` folder.
void _deleteBlockCache() {
  final root = Pdfrx.cacheDirectoryPath;
  if (root == null) {
    return;
  }
  // Synchronous, though on the UI thread: the folder holds one sparse file per book, which deletes
  // at once.
  try {
    Directory('$root${Platform.pathSeparator}pdfrx.cache')
        .deleteSync(recursive: true);
  } on FileSystemException {
    // There was no cache to delete.
  }
}
