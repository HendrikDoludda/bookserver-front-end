import 'dart:async';
import 'dart:math' as math;

import 'package:bookserver/data/photo_items.dart';
import 'package:bookserver/data/photo_source.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/full_screen_route.dart';
import 'package:bookserver/ui/photos/photo_details.dart';
import 'package:bookserver/ui/photos/photo_pages.dart';
import 'package:bookserver/ui/photos/viewed_photo.dart';
import 'package:bookserver/ui/preferences_scope.dart';
import 'package:bookserver/ui/readers/page_turner.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// Opens the photo at [index] of [pages] in a [PhotoViewer]; answers the index of the one looked at
/// last, once it closes.
Future<int> viewPhoto(
  BuildContext context, {
  required PhotoSource source,
  required PhotoPages<Object> pages,
  required int index,
}) async {
  var last = index;
  await Navigator.of(context).push(
    FullScreenRoute<void>(
      builder: (_) => PhotoViewer(
        source: source,
        pages: pages,
        initialIndex: index,
        onShown: (index) => last = index,
      ),
    ),
  );
  return last;
}

/// Scrolls what lies from [top], [extent] high, to the middle of the screen, unless all of it is on
/// screen already.
void bringIntoView(ScrollController controller, double top, double extent) {
  final position = controller.position;
  final screen = position.viewportDimension;
  if (top < position.pixels || top + extent > position.pixels + screen) {
    controller.jumpTo(
      (top - (screen - extent) / 2).clamp(0, position.maxScrollExtent),
    );
  }
}

/// The photos of [pages] one at a time on black, from the one at [initialIndex]: a swipe or an
/// arrow key goes to the next, a pinch or a double tap zooms, and a tap shows and hides the bar. Its
/// slideshow goes on by itself, from the last to the first, until anything else is done.
class PhotoViewer extends StatefulWidget {
  const PhotoViewer({
    super.key,
    required this.source,
    required this.pages,
    required this.initialIndex,
    required this.onShown,
  });

  /// How long a photo stays on screen before its original loads: those swiped past load none.
  static const rest = Duration(milliseconds: 250);

  static const doubleTapScale = 2.5;

  final PhotoSource source;
  final PhotoPages<Object> pages;
  final int initialIndex;

  /// Told the index of the photo on screen whenever that changes.
  final ValueChanged<int> onShown;

  @override
  State<PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<PhotoViewer> {
  final _turner = GlobalKey<PageTurnerState>();
  late var _index = widget.initialIndex;

  /// The photo on screen, kept while the list behind it changes.
  late SourcePhoto? _photo = widget.pages.photoAt(_index);

  /// The photo whose original loads first; its neighbours' follow once it is in.
  late var _restedAt = _index;

  /// The keys of the photos in the tree whose originals came in, and of those whose failed.
  final _originals = <String>{};
  final _failed = <String>{};
  Timer? _resting;
  var _barShown = true;

  /// Whether the slideshow plays.
  var _playing = false;

  /// Runs while the slideshow shows the photo on screen; none before its original is in.
  Timer? _next;

  /// Whether the turn under way is the viewer's own, not the user's.
  var _turning = false;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    widget.pages.addListener(_listChanged);
    _lifecycle = AppLifecycleListener(onHide: _pause);
    _wantAround();
  }

  @override
  void dispose() {
    widget.pages.removeListener(_listChanged);
    _resting?.cancel();
    _next?.cancel();
    _lifecycle.dispose();
    if (_playing) {
      unawaited(_keepAwake(false));
    }
    super.dispose();
  }

  void _wantAround() =>
      widget.pages.want(math.max(0, _index - 10), _index + 10);

  void _play() {
    setState(() {
      _playing = true;
      _barShown = false;
    });
    unawaited(_keepAwake(true));
    _countDown();
  }

  void _pause() {
    if (!_playing) {
      return;
    }
    _next?.cancel();
    _next = null;
    _turning = false;
    setState(() {
      _playing = false;
      _barShown = true;
    });
    unawaited(_keepAwake(false));
  }

  Future<void> _keepAwake(bool on) async {
    try {
      await WakelockPlus.toggle(enable: on);
    } on Exception catch (error) {
      // A Linux desktop without a screen saver service has nothing to ask.
      debugPrint('The screen may sleep during the slideshow: $error');
    }
  }

  /// Starts the time of the photo on screen, once its original is in or has failed.
  void _countDown() {
    final key = _photo?.key;
    if (!_playing ||
        _next != null ||
        !(_originals.contains(key) || _failed.contains(key))) {
      return;
    }
    final seconds = PreferencesScope.read(context).preferences.slideshowSeconds;
    _next = Timer(Duration(seconds: seconds), _showNext);
  }

  void _countDownAnew() {
    _next?.cancel();
    _next = null;
    _countDown();
  }

  void _showNext() {
    _next = null;
    if (widget.pages.count < 2) {
      _pause();
      return;
    }
    _turning = true;
    if (_index + 1 < widget.pages.count) {
      _turner.currentState?.turnToNext();
    } else {
      _turner.currentState?.turnTo(0);
    }
  }

  void _turned(int index) {
    if (!_turning) {
      _pause();
    }
    _turning = false;
    setState(() {
      _index = index;
      _photo = widget.pages.photoAt(index);
    });
    widget.onShown(index);
    _wantAround();
    _resting?.cancel();
    _resting = Timer(
      PhotoViewer.rest,
      () => setState(() => _restedAt = _index),
    );
    _countDownAnew();
  }

  /// Keeps the photo on screen where the list has moved it, as after a scan.
  void _listChanged() {
    final count = widget.pages.count;
    if (count == 0) {
      Navigator.of(context).removeRoute(ModalRoute.of(context)!);
      return;
    }
    final photo = _photo;
    setState(() => _index = math.min(_index, count - 1));
    if (photo == null) {
      setState(() => _photo = widget.pages.photoAt(_index));
      return;
    }
    if (widget.pages.photoAt(_index)?.key == photo.key) {
      return;
    }
    switch (widget.pages.find(photo.key, near: _index)) {
      case null:
        break;
      case -1:
        setState(() => _photo = widget.pages.photoAt(_index));
        widget.onShown(_index);
        _countDownAnew();
      case final moved:
        // Once the page turner has taken over the new count.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _turning = true;
          _turner.currentState?.turnTo(moved);
          _turning = false;
        });
    }
  }

  void _tapped() {
    if (_playing) {
      _pause();
    } else {
      setState(() => _barShown = !_barShown);
    }
  }

  void _showDetails(PhotoDetailsSource source) {
    if (_photo case final photo?) {
      unawaited(showPhotoDetails(context, source, photo.key));
    }
  }

  SourcePhoto? _photoAt(int index) =>
      index == _index ? _photo : widget.pages.photoAt(index);

  Widget _page(BuildContext context, int index, int decodeWidth) {
    final photo = _photoAt(index);
    return ViewedPhoto(
      key: ValueKey(photo?.key),
      source: widget.source,
      photo: photo,
      loadOriginal:
          index == _restedAt ||
          ((index - _restedAt).abs() == 1 &&
              _originals.contains(_photoAt(_restedAt)?.key)),
      onOriginal: () {
        if (photo != null && _originals.add(photo.key)) {
          setState(() {});
          _countDown();
        }
      },
      onFailed: () {
        if (photo != null && _failed.add(photo.key)) {
          _countDown();
        }
      },
      onGone: () {
        _originals.remove(photo?.key);
        _failed.remove(photo?.key);
      },
    );
  }

  double? _shapeOf(int index) => switch (_photoAt(index)) {
    SourcePhoto(:final width, :final height) when height > 0 => width / height,
    _ => null,
  };

  @override
  Widget build(BuildContext context) => Theme(
    data: darkTheme,
    child: Builder(
      builder: (context) {
        final black = Theme.of(context).colorScheme.scrim;
        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                Navigator.of(context).maybePop(),
          },
          child: Scaffold(
            backgroundColor: black,
            body: Stack(
              fit: StackFit.expand,
              children: [
                NotificationListener<ScrollStartNotification>(
                  onNotification: (scroll) {
                    // A finger's drag has details; the slideshow's own turn has none.
                    if (scroll.dragDetails != null) {
                      _pause();
                    }
                    return false;
                  },
                  child: PageTurner(
                    key: _turner,
                    count: widget.pages.count,
                    initialIndex: _index,
                    pageShape: _shapeOf,
                    doubleTapScale: PhotoViewer.doubleTapScale,
                    edgesTurn: false,
                    onPageChanged: _turned,
                    onTap: _tapped,
                    onZoomed: _pause,
                    pageBuilder: _page,
                  ),
                ),
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: _bar(context, black),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );

  Widget _bar(BuildContext context, Color black) => ExcludeSemantics(
    excluding: !_barShown,
    child: ExcludeFocus(
      excluding: !_barShown,
      child: IgnorePointer(
        ignoring: !_barShown,
        child: AnimatedOpacity(
          opacity: _barShown ? 1 : 0,
          duration: Durations.short4,
          child: AppBar(
            backgroundColor: black.withValues(alpha: 0.6),
            title: switch (_photo) {
              final photo? => FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(takenText(context, photo.takenAt)),
              ),
              null => null,
            },
            actions: [
              IconButton(
                icon: const Icon(Icons.play_arrow),
                tooltip: context.t('photos.slideshow_play'),
                onPressed: widget.pages.count < 2 ? null : _play,
              ),
              _timeButton(context),
              if (widget.source case final PhotoDetailsSource source)
                IconButton(
                  icon: const Icon(Icons.info_outline),
                  tooltip: context.t('photos.details'),
                  onPressed: _photo == null ? null : () => _showDetails(source),
                ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _timeButton(BuildContext context) {
    final preferences = PreferencesScope.of(context);
    return PopupMenuButton<int>(
      icon: const Icon(Icons.timer_outlined),
      tooltip: context.t('photos.slideshow_time'),
      onSelected: preferences.setSlideshowSeconds,
      itemBuilder: (context) => [
        for (final seconds in Preferences.slideshowTimes)
          CheckedPopupMenuItem(
            value: seconds,
            checked: seconds == preferences.preferences.slideshowSeconds,
            child: Text(context.plural('photos.slideshow_seconds', seconds)),
          ),
      ],
    );
  }
}
