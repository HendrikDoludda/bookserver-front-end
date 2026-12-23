import 'package:bookserver/ui/readers/spreads.dart';
import 'package:bookserver/ui/readers/tap_zones.dart';
import 'package:bookserver/ui/readers/zoom.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// The widest, in pixels, a reader decodes a page's pictures: twice the window's shorter side.
/// Taken once while a book is open, so resizing the window or turning the phone fetches no page
/// again; the shorter side doesn't change when the phone turns.
// Sharp up to a 2× zoom, where a full-size scan would decode to about 100 MB.
int pageDecodeWidth(BuildContext context) =>
    (MediaQuery.sizeOf(context).shortestSide *
            MediaQuery.devicePixelRatioOf(context) *
            2)
        .round();

/// A comic page's usual shape, for a page in a pair that neither it nor its partner gives one.
const _comicPage = 2 / 3;

/// Shows [count] pages, turned by a swipe, the arrow keys or a tap on either edge: one page a
/// turn, or as [spreads] groups them, two side by side. Right to left with [rightToLeft]: then
/// page 1 is at the right, a pair's later page on the left, and a swipe to the right, the left
/// arrow and the left edge go forward.
///
/// Every turn shows at one zoom step — [initialZoom] until [PageTurnerState.zoomTo] picks another —
/// and a pinch zooms freely on top of it until the next turn; a pair zooms as one.
///
/// [pageBuilder] builds page `index`; a picture on it is decoded at most `decodeWidth` pixels
/// wide.
class PageTurner extends StatefulWidget {
  const PageTurner({
    super.key,
    required this.count,
    required this.pageBuilder,
    this.initialIndex = 0,
    this.spreads,
    this.rightToLeft = false,
    this.initialZoom = ZoomStep.fitPage,
    this.pageShape,
    this.onPageChanged,
    this.onTap,
    this.onPinch,
    this.onZoomed,
    this.doubleTapScale,
    this.edgesTurn = true,
  }) : assert(count > 0 && initialIndex >= 0 && initialIndex < count);

  final int count;
  final Widget Function(BuildContext context, int index, int decodeWidth)
  pageBuilder;

  /// The page shown first.
  final int initialIndex;

  /// What each turn shows of the [count] pages, one or two side by side; without it, one page a
  /// turn. Another grouping keeps the page on screen.
  final PageSpreads? spreads;

  /// Whether the pages run right to left, as a manga's do.
  final bool rightToLeft;

  /// The zoom step every turn shows at first.
  final ZoomStep initialZoom;

  /// Page `index`'s width divided by its height, which fitting its width needs; where it gives
  /// none, a page alone is taken to have the window's shape, and one of a pair its partner's.
  final double? Function(int index)? pageShape;

  /// Called with the page the turner now counts as on screen: the one a jump went to, else the
  /// first of the pair a turn lands on.
  final ValueChanged<int>? onPageChanged;

  /// Called for a tap in the middle of a page that nothing on it took, such as a link.
  final VoidCallback? onTap;

  /// Called when a pinch has left the page at another scale than its zoom step's.
  final VoidCallback? onPinch;

  /// Called as the page on screen grows past its full size.
  final VoidCallback? onZoomed;

  /// How far a double tap zooms in on the place tapped, a second one going back to the zoom step;
  /// none without it. With it, a single tap counts only once no second one followed.
  final double? doubleTapScale;

  /// Whether a tap on either edge turns the page rather than calling [onTap].
  final bool edgesTurn;

  /// The page turner that shows [context], to turn its pages from inside one.
  static PageTurnerState of(BuildContext context) =>
      context.findAncestorStateOfType<PageTurnerState>()!;

  @override
  State<PageTurner> createState() => PageTurnerState();
}

class PageTurnerState extends State<PageTurner>
    with SingleTickerProviderStateMixin {
  /// What each turn shows.
  late var _turns = widget.spreads ?? PageSpreads.single(widget.count);

  /// The page counted as on screen: the one the turner opened on or jumped to, else the first of
  /// the pair a turn landed on.
  late var _page = widget.initialIndex;

  /// The turn on screen.
  late var _turn = _turns.turnOf(_page) ?? 0;

  late var _pages = PageController(initialPage: _turn);

  /// Counts the groupings the pages were shown in: each gets a PageView of its own.
  var _grouping = 0;

  /// The page a jump goes to, while it goes.
  int? _jumpingTo;

  final _moving = ValueNotifier(false);

  /// Whether the pages are moving: a swipe, a turn, a link's jump.
  ValueListenable<bool> get moving => _moving;

  // One zoom for every turn: a turn sets it to the step, and while a turn is zoomed no swipe
  // reaches the turns beside it.
  late final _zoom = _PageZoom(_keptOnPage);

  var _zoomed = false;
  late final int _decodeWidth = pageDecodeWidth(context);
  late var _step = widget.initialZoom;

  /// The pages' size, once they are laid out.
  Size? _size;

  /// The scale when the gesture on a page started, to tell a pinch from a drag.
  var _scaleAtStart = 1.0;

  /// Moves the zoom to where a double tap sends it, along [_zoomPath].
  AnimationController? _zooming;
  Animation<Matrix4>? _zoomPath;

  /// Where the last double tap landed.
  var _doubleTappedAt = Offset.zero;

  @override
  void initState() {
    super.initState();
    _zoom.addListener(_zoomChanged);
  }

  @override
  void didUpdateWidget(PageTurner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.spreads != oldWidget.spreads ||
        widget.count != oldWidget.count) {
      _regroup();
    } else if (widget.rightToLeft != oldWidget.rightToLeft) {
      // A page wider than the window starts on the other side.
      _showStepSoon();
    }
  }

  /// Shows the page on screen in the new grouping, without reporting it: it is still on screen.
  void _regroup() {
    _turns = widget.spreads ?? PageSpreads.single(widget.count);
    _page = _page.clamp(0, widget.count - 1);
    _turn = _turns.turnOf(_page) ?? 0;
    // A new PageView, as the old one would carry its scroll offset over to a new controller rather
    // than open it at its page.
    final old = _pages;
    _pages = PageController(initialPage: _turn);
    _grouping++;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      old.dispose();
      if (mounted) {
        // A swipe the regrouping cut short never ends.
        _moving.value = false;
        _showStep(_turn);
      }
    });
  }

  @override
  void dispose() {
    _zooming?.dispose();
    _pages.dispose();
    _moving.dispose();
    _zoom.dispose();
    super.dispose();
  }

  bool _scrolled(ScrollNotification notification) {
    if (notification.depth == 0) {
      if (notification is ScrollStartNotification) {
        _moving.value = true;
      } else if (notification is ScrollEndNotification) {
        _moving.value = false;
        // Only once a swipe has settled: a page zoomed past its width would stop it midway.
        _showStep(_turn);
      }
    }
    return false;
  }

  void _zoomChanged() {
    // A pinch back to full size can leave the scale a rounding error above 1.
    final zoomed = _zoom.value.getMaxScaleOnAxis() > 1.01;
    if (zoomed != _zoomed) {
      setState(() => _zoomed = zoomed);
      if (zoomed) {
        widget.onZoomed?.call();
      }
    }
  }

  /// Shows every turn at [step] from now on, the one on screen at once.
  void zoomTo(ZoomStep step) {
    _step = step;
    _showStep(_turn);
  }

  void _showStep(int turn) {
    _zooming?.stop();
    final size = _size;
    if (size == null) {
      return;
    }
    _zoom.show(_stepOf(turn, size));
  }

  Matrix4 _stepOf(int turn, Size size) => zoomOf(
    _step,
    _shapeOf(turn) ?? size.aspectRatio,
    size,
    rightToLeft: widget.rightToLeft,
  );

  void _doubleTapped() {
    final size = _size;
    final scale = widget.doubleTapScale;
    if (size == null || scale == null) {
      return;
    }
    final target = _zoomed
        ? _stepOf(_turn, size)
        : _keptOnPage(
            Matrix4.diagonal3Values(scale, scale, 1)..setTranslationRaw(
              _doubleTappedAt.dx * (1 - scale),
              _doubleTappedAt.dy * (1 - scale),
              0,
            ),
          );
    final zooming = _zooming ??= AnimationController(
      vsync: this,
      duration: Durations.short4,
    )..addListener(() => _zoom.show(_zoomPath!.value));
    _zoomPath = Matrix4Tween(
      begin: _zoom.value,
      end: target,
    ).animate(CurvedAnimation(parent: zooming, curve: Easing.standard));
    zooming.forward(from: 0);
  }

  /// [value] kept on the turn on screen, as a gesture leaves it.
  Matrix4 _keptOnPage(Matrix4 value) {
    final size = _size;
    if (size == null) {
      return value;
    }
    return keepOnPage(value, _shapeOf(_turn) ?? size.aspectRatio, size);
  }

  /// [_showStep] after this frame, for a change the framework reports while it builds or lays out.
  void _showStepSoon() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) {
      _showStep(_turn);
    }
  });

  /// The shapes of a pair's pages: one without a shape takes its partner's.
  (double, double) _pairShapes(int first, int second) {
    final a = widget.pageShape?.call(first);
    final b = widget.pageShape?.call(second);
    return (a ?? b ?? _comicPage, b ?? a ?? _comicPage);
  }

  /// Turn [turn]'s width divided by its height: a pair's pages side by side at one height, a page
  /// on its side beside an empty half; for a page alone in the middle, its own shape, if it has
  /// one.
  double? _shapeOf(int turn) {
    final spread = _turns.spreads[turn];
    if (spread.second case final second?) {
      final (a, b) = _pairShapes(spread.first, second);
      return a + b;
    }
    if (spread.side case SpreadSide.left || SpreadSide.right) {
      return 2 * (widget.pageShape?.call(spread.first) ?? _comicPage);
    }
    return widget.pageShape?.call(spread.first);
  }

  /// Goes straight to page [index] — the turn that shows it — at the zoom step, as a link does.
  void turnTo(int index) {
    final turn = _turns.turnOf(index);
    if (turn == null) {
      return;
    }
    _showStep(turn);
    if (turn != _turn) {
      _jumpingTo = index;
      _pages.jumpToPage(turn);
      _jumpingTo = null;
    } else if (index != _page) {
      // On screen already, beside the page counted as current.
      setState(() => _page = index);
      widget.onPageChanged?.call(index);
    }
  }

  /// Slides to the next turn, as the arrow key does; stays on the last.
  void turnToNext() => _turnBy(1);

  void _turnBy(int by) {
    final target = _turn + by;
    if (target < 0 || target >= _turns.length) {
      return;
    }
    // At once, so the turn slides in at its step.
    _showStep(target);
    _pages.animateToPage(
      target,
      duration: Durations.medium2,
      curve: Easing.standard,
    );
  }

  void _turnChanged(int turn) {
    // A jump lands on the page it went to; a swipe, a key or a tap on the turn's first page.
    final page = switch (_jumpingTo) {
      final target? when _turns.turnOf(target) == turn => target,
      _ => _turns.spreads[turn].first,
    };
    setState(() {
      _turn = turn;
      _page = page;
    });
    widget.onPageChanged?.call(page);
  }

  void _tapped(TapUpDetails details) {
    final width = context.size?.width;
    if (width == null) {
      return;
    }
    if (!widget.edgesTurn) {
      widget.onTap?.call();
      return;
    }
    final dx = details.localPosition.dx;
    switch (tapZoneAt(dx, width, rightToLeft: widget.rightToLeft)) {
      case TapZone.previous:
        _turnBy(-1);
      case TapZone.next:
        _turnBy(1);
      case TapZone.middle:
        widget.onTap?.call();
    }
  }

  void _interactionEnded(ScaleEndDetails details) {
    final scale = _zoom.value.getMaxScaleOnAxis();
    if ((scale / _scaleAtStart - 1).abs() > 0.01) {
      widget.onPinch?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    // The turn that goes to the right on screen.
    final rightward = widget.rightToLeft ? -1 : 1;
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        if (size != _size) {
          // A step such as fit width depends on the window.
          _size = size;
          _showStepSoon();
        }
        return _pagesIn(context, rightward);
      },
    );
  }

  Widget _pagesIn(BuildContext context, int rightward) {
    return GestureDetector(
      onTapUp: _tapped,
      onDoubleTapDown: widget.doubleTapScale == null
          ? null
          : (details) => _doubleTappedAt = details.localPosition,
      onDoubleTap: widget.doubleTapScale == null ? null : _doubleTapped,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
              _turnBy(-rightward),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
              _turnBy(rightward),
        },
        child: Focus(
          autofocus: true,
          child: NotificationListener<ScrollNotification>(
            onNotification: _scrolled,
            child: PageView.builder(
              key: ValueKey(_grouping),
              controller: _pages,
              // A PageView also runs right to left in a language written that way; the pages
              // follow the reading mode alone.
              reverse:
                  widget.rightToLeft !=
                  (Directionality.of(context) == TextDirection.rtl),
              // Builds the turn on either side as well, so the next one is loaded before it's
              // turned to.
              allowImplicitScrolling: true,
              physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
              itemCount: _turns.length,
              onPageChanged: _turnChanged,
              itemBuilder: (context, turn) => InteractiveViewer(
                transformationController: _zoom,
                minScale: 1,
                // Room above the largest step, 300 %.
                maxScale: 4,
                onInteractionStart: (_) {
                  _zooming?.stop();
                  _scaleAtStart = _zoom.value.getMaxScaleOnAxis();
                },
                onInteractionEnd: _interactionEnded,
                child: _shownAt(context, turn),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// What turn [turn] shows: a page alone in the middle as the page builds itself, else pages side
  /// by side, fitted whole as one — a pair's later page on the left when right to left, a page on
  /// its declared side beside an empty half.
  Widget _shownAt(BuildContext context, int turn) {
    final spread = _turns.spreads[turn];
    Widget page(int index, double shape) => AspectRatio(
      aspectRatio: shape,
      child: widget.pageBuilder(context, index, _decodeWidth),
    );
    final List<Widget> halves;
    switch (spread) {
      case Spread(:final first, :final second?):
        final (firstShape, secondShape) = _pairShapes(first, second);
        final pair = [page(first, firstShape), page(second, secondShape)];
        halves = widget.rightToLeft ? pair.reversed.toList() : pair;
      case Spread(:final first, side: final side?)
          when side != SpreadSide.center:
        final shape = widget.pageShape?.call(first) ?? _comicPage;
        final alone = page(first, shape);
        final empty = AspectRatio(aspectRatio: shape);
        halves = side == SpreadSide.left ? [alone, empty] : [empty, alone];
      case Spread(:final first):
        return widget.pageBuilder(context, first, _decodeWidth);
    }
    return Center(
      child: AspectRatio(
        aspectRatio: _shapeOf(turn)!,
        child: Row(
          // The pages lie by the reading mode alone, as the turns do.
          textDirection: TextDirection.ltr,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: halves,
        ),
      ),
    );
  }
}

/// The zoom the turns share, kept on the turn on screen however a gesture moves it.
class _PageZoom extends TransformationController {
  _PageZoom(this._keep);

  final Matrix4 Function(Matrix4 value) _keep;

  /// Shows [value] as it is: a zoom step, which keeps its turn on screen already.
  void show(Matrix4 value) => super.value = value;

  // Every pinch, drag and glide after a flick writes through here.
  @override
  set value(Matrix4 value) => super.value = _keep(value);
}
