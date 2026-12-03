import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/notice.dart';
import 'package:bookserver/ui/preferences_scope.dart';
import 'package:bookserver/ui/readers/double_pages_button.dart';
import 'package:bookserver/ui/readers/page_column.dart';
import 'package:bookserver/ui/readers/page_turner.dart';
import 'package:bookserver/ui/readers/progress_saver.dart';
import 'package:bookserver/ui/readers/reader_frame.dart';
import 'package:bookserver/ui/readers/reading_mode_button.dart';
import 'package:bookserver/ui/readers/spreads.dart';
import 'package:bookserver/ui/readers/zoom.dart';
import 'package:bookserver/ui/server_image.dart';
import 'package:material_ui/material_ui.dart';

/// Reads a CBZ or image-folder book in the user's mode: right to left or left to right, one page
/// a turn — two side by side where the device's preferences ask for them and the window is wider
/// than tall — or top to bottom in one scrolling column.
class PageReader extends StatefulWidget {
  const PageReader({super.key, required this.session, required this.book});

  final SessionController session;
  final Book book;

  @override
  State<PageReader> createState() => _PageReaderState();
}

class _PageReaderState extends State<PageReader> {
  final _frame = GlobalKey<ReaderFrameState>();
  final _turner = GlobalKey<PageTurnerState>();
  List<BookPage>? _pages;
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
  ProgressSaver? _saver;

  /// The zoom step the pages show at while the book is open, and whether a pinch has left it.
  var _zoom = ZoomStep.fitPage;
  var _pinched = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _saver?.close();
    super.dispose();
  }

  void _retry() {
    setState(() => _errorKey = null);
    _load();
  }

  Future<void> _load() async {
    try {
      final (pages, details) = await widget.session.authorized((
        api,
        sessionToken,
      ) async {
        final browse = BrowseApi(api);
        final pages = browse.pagesOf(widget.book.id, sessionToken);
        final details = browse.book(widget.book.id, sessionToken);
        // Both asked at once. Future.wait answers once both have, with the first failure if any,
        // so a failure of the other is never left unhandled.
        await Future.wait([pages, details]);
        return (await pages, await details);
      });
      if (mounted) {
        final opening = details.progress.openAt(pages.length);
        setState(() {
          _pages = pages;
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
          );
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

  @override
  Widget build(BuildContext context) {
    final count = _pages?.length ?? 0;
    final turning = count > 0 && _mode != ReadingMode.continuous;
    final spreads =
        turning &&
            PreferencesScope.of(context).preferences.doublePages &&
            pairsFit(context)
        ? _pairs
        : null;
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
        if (turning)
          ZoomButton(step: _pinched ? null : _zoom, onChanged: _setZoom),
        if (turning && pairsFit(context)) const DoublePagesButton(),
      ],
      status: count > 0 ? Text(_status(context, spreads, count)) : null,
      body: _body(context, spreads),
    );
  }

  /// "Page X of Y", or "Pages X–Y of Z" while two are on screen.
  String _status(BuildContext context, PageSpreads? spreads, int count) =>
      switch (_spreadShown(spreads)) {
        Spread(:final first, :final second?) => context.t('reader.pages_of', {
          'first': first + 1,
          'last': second + 1,
          'count': count,
        }),
        _ => context.t('reader.page_of', {'page': _index + 1, 'count': count}),
      };

  /// The pages on screen while [spreads] group them; null without spreads.
  Spread? _spreadShown(PageSpreads? spreads) {
    if (spreads == null) {
      return null;
    }
    final turn = spreads.turnOf(_index);
    return turn == null ? null : spreads.spreads[turn];
  }

  /// Marks the book finished once its last page is on screen without a turn: as the book opens,
  /// as two pages pair up, as the window turns.
  void _noteShown(int last, int count) {
    if (last == _lastShown) {
      return;
    }
    _lastShown = last;
    if (last == count - 1) {
      // After the frame: a save starts a request, which a build must not.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _saver?.ended(last, count);
        }
      });
    }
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
    Widget page(BuildContext context, int index, int decodeWidth) => _Page(
      image: ResizeImage(
        ServerImage(
          widget.session,
          pagePath(widget.book.id, pages[index].number),
        ),
        width: decodeWidth,
      ),
    );
    // Of two pages on screen, the later one is the place saved.
    int lastOf(int index) => switch (spreads?.turnOf(index)) {
      final turn? => spreads!.spreads[turn].last,
      null => index,
    };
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
    }

    void toggleBar() => _frame.currentState?.toggleBar();
    // Either one takes over at the page the other was on.
    if (_mode == ReadingMode.continuous) {
      return PageColumn(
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
