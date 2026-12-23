import 'dart:async';
import 'dart:math' as math;

import 'package:bookserver/data/photos_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/full_screen_route.dart';
import 'package:bookserver/ui/photos/photo_details.dart';
import 'package:bookserver/ui/photos/photo_pages.dart';
import 'package:bookserver/ui/photos/viewed_photo.dart';
import 'package:bookserver/ui/readers/page_turner.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Opens the photo at [index] of [pages] in a [PhotoViewer]; answers the index of the one looked at
/// last, once it closes.
Future<int> viewPhoto(
  BuildContext context, {
  required SessionController session,
  required PhotoPages<Object> pages,
  required int index,
}) async {
  var last = index;
  await Navigator.of(context).push(
    FullScreenRoute<void>(
      builder: (_) => PhotoViewer(
        session: session,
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
/// arrow key goes to the next, a pinch or a double tap zooms, and a tap shows and hides the bar.
class PhotoViewer extends StatefulWidget {
  const PhotoViewer({
    super.key,
    required this.session,
    required this.pages,
    required this.initialIndex,
    required this.onShown,
  });

  /// How long a photo stays on screen before its original loads: those swiped past load none.
  static const rest = Duration(milliseconds: 250);

  static const doubleTapScale = 2.5;

  final SessionController session;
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
  late Photo? _photo = widget.pages.photoAt(_index);

  /// The photo whose original loads first; its neighbours' follow once it is in.
  late var _restedAt = _index;

  /// The ids of the photos whose originals came in.
  final _originals = <int>{};
  Timer? _resting;
  var _barShown = true;

  @override
  void initState() {
    super.initState();
    widget.pages.addListener(_listChanged);
    _wantAround();
  }

  @override
  void dispose() {
    widget.pages.removeListener(_listChanged);
    _resting?.cancel();
    super.dispose();
  }

  void _wantAround() =>
      widget.pages.want(math.max(0, _index - 10), _index + 10);

  void _turned(int index) {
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
    if (widget.pages.photoAt(_index)?.id == photo.id) {
      return;
    }
    switch (widget.pages.find(photo.id, near: _index)) {
      case null:
        break;
      case -1:
        setState(() => _photo = widget.pages.photoAt(_index));
        widget.onShown(_index);
      case final moved:
        // Once the page turner has taken over the new count.
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _turner.currentState?.turnTo(moved),
        );
    }
  }

  void _showDetails() {
    if (_photo case final photo?) {
      unawaited(showPhotoDetails(context, widget.session, photo.id));
    }
  }

  Photo? _photoAt(int index) =>
      index == _index ? _photo : widget.pages.photoAt(index);

  Widget _page(BuildContext context, int index, int decodeWidth) {
    final photo = _photoAt(index);
    return ViewedPhoto(
      key: ValueKey(photo?.id),
      session: widget.session,
      photo: photo,
      loadOriginal:
          index == _restedAt ||
          ((index - _restedAt).abs() == 1 &&
              _originals.contains(_photoAt(_restedAt)?.id)),
      onOriginal: () {
        if (photo != null && _originals.add(photo.id)) {
          setState(() {});
        }
      },
    );
  }

  double? _shapeOf(int index) => switch (_photoAt(index)) {
    Photo(:final width, :final height) when height > 0 => width / height,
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
                PageTurner(
                  key: _turner,
                  count: widget.pages.count,
                  initialIndex: _index,
                  pageShape: _shapeOf,
                  doubleTapScale: PhotoViewer.doubleTapScale,
                  edgesTurn: false,
                  onPageChanged: _turned,
                  onTap: () => setState(() => _barShown = !_barShown),
                  pageBuilder: _page,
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
              final photo? => Text(takenText(context, photo.takenAt)),
              null => null,
            },
            actions: [
              IconButton(
                icon: const Icon(Icons.info_outline),
                tooltip: context.t('photos.details'),
                onPressed: _photo == null ? null : _showDetails,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
