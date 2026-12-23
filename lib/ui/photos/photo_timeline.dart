import 'dart:async';
import 'dart:math' as math;

import 'package:bookserver/data/photos_api.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/photos/month_scroll_thumb.dart';
import 'package:bookserver/ui/photos/photo_tile.dart';
import 'package:bookserver/ui/photos/photo_viewer.dart';
import 'package:bookserver/ui/photos/timeline_layout.dart';
import 'package:bookserver/ui/photos/timeline_pages.dart';
import 'package:bookserver/ui/platform.dart';
import 'package:bookserver/ui/preferences_scope.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// The scrolling part of a photo library: its headings and photos, and the handle that scrolls
/// along the months.
class PhotoTimeline extends StatefulWidget {
  const PhotoTimeline({super.key, required this.session, required this.pages});

  final SessionController session;
  final TimelinePages pages;

  @override
  State<PhotoTimeline> createState() => _PhotoTimelineState();
}

class _PhotoTimelineState extends State<PhotoTimeline> {
  /// How long a dragged handle rests before the photos there load.
  static const _rest = Duration(milliseconds: 150);

  final _controller = ScrollController();
  TimelineLayout? _layout;
  Timer? _resting;
  var _dragging = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_scrolled);
  }

  @override
  void dispose() {
    _resting?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _scrolled() {
    _resting?.cancel();
    if (_dragging) {
      _resting = Timer(_rest, _wantShown);
    } else {
      _wantShown();
    }
  }

  void _setDragging(bool dragging) {
    _dragging = dragging;
    if (!dragging) {
      _resting?.cancel();
      _wantShown();
    }
  }

  /// Asks for the photos on screen, and a screenful before and after them.
  void _wantShown() {
    if (!mounted || !_controller.hasClients) {
      return;
    }
    final position = _controller.position;
    if (!position.hasViewportDimension) {
      return;
    }
    final screen = position.viewportDimension;
    final shown = _layout?.photosBetween(
      position.pixels - screen,
      position.pixels + 2 * screen,
    );
    if (shown != null) {
      widget.pages.want(shown.first, shown.last);
    }
  }

  /// Opens the photo at [index]; closed again, the photo looked at last is in view.
  Future<void> _open(int index) async {
    final last = await viewPhoto(
      context,
      session: widget.session,
      pages: widget.pages,
      index: index,
    );
    final layout = _layout;
    if (mounted &&
        _controller.hasClients &&
        layout != null &&
        last < layout.photoCount) {
      final place = layout.placeOf(last);
      bringIntoView(_controller, place.scrollOffset, place.mainAxisExtent);
    }
  }

  /// The layout for [width], worked out again only when something it depends on changed; the photo
  /// at the top stays there.
  TimelineLayout _layoutFor(BuildContext context, double width) {
    final months = [
      for (final month in widget.pages.months!.months)
        if (month.count > 0) month,
    ];
    final headingHeight =
        Spacing.large +
        heightOfLines(context, 1, _headingStyle(context)) +
        Spacing.small;
    final rightToLeft = Directionality.of(context) == TextDirection.rtl;
    final old = _layout;
    if (old != null &&
        identical(_laidOut, widget.pages.months) &&
        old.width == width &&
        old.headingHeight == headingHeight &&
        old.rightToLeft == rightToLeft) {
      return old;
    }
    final layout = TimelineLayout(
      months: months,
      width: width,
      maxTileWidth: Photos.maxTileWidth,
      gap: Photos.gap,
      headingHeight: headingHeight,
      rightToLeft: rightToLeft,
    );
    if (old != null && _controller.hasClients) {
      final position = _controller.position;
      if (position.hasPixels) {
        // Without notifying: this runs while the timeline is being laid out.
        position.correctPixels(layout.offsetFrom(old, position.pixels));
      }
    }
    _laidOut = widget.pages.months;
    _layout = layout;
    WidgetsBinding.instance.addPostFrameCallback((_) => _wantShown());
    return layout;
  }

  /// The months [_layout] was worked out for.
  PhotoMonths? _laidOut;

  TextStyle _headingStyle(BuildContext context) =>
      Theme.of(context).textTheme.titleMedium!;

  Widget _child(BuildContext context, TimelineLayout layout, int index) {
    final (:month, :photo) = layout.childAt(index);
    if (photo != null) {
      return PhotoTile(
        session: widget.session,
        photo: widget.pages.photoAt(photo),
        onTap: () => _open(photo),
      );
    }
    final date = layout.months[month].month;
    return Padding(
      padding: const EdgeInsetsDirectional.only(
        start: Spacing.medium,
        bottom: Spacing.small,
      ),
      child: Align(
        alignment: AlignmentDirectional.bottomStart,
        child: Semantics(
          header: true,
          child: Text(
            MaterialLocalizations.of(context)
                .formatMonthYear(DateTime(date.year, date.month)),
            style: _headingStyle(context),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final onLeft =
        isPhoneOrTablet() &&
        PreferencesScope.of(context).preferences.handedness == Handedness.left;
    final padding = MediaQuery.paddingOf(context);
    return Padding(
      padding: EdgeInsets.only(left: padding.left, right: padding.right),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final layout = _layoutFor(context, math.max(0, constraints.maxWidth));
          return Stack(
            children: [
              // The controller stays silent when only the length changes, which moves the handle.
              NotificationListener<ScrollMetricsNotification>(
                onNotification: (_) {
                  setState(() {});
                  return false;
                },
                child: ScrollConfiguration(
                  // The handle takes the place of a desktop's scroll bar.
                  behavior: ScrollConfiguration.of(context)
                      .copyWith(scrollbars: false),
                  child: CustomScrollView(
                    controller: _controller,
                    slivers: [
                      SliverPadding(
                        padding: EdgeInsets.only(bottom: padding.bottom),
                        sliver: SliverGrid.builder(
                          gridDelegate: TimelineGridDelegate(layout),
                          itemCount: layout.childCount,
                          itemBuilder: (context, index) =>
                              _child(context, layout, index),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Positioned.fill(
                bottom: padding.bottom,
                child: MonthScrollThumb(
                  controller: _controller,
                  layout: layout,
                  onLeft: onLeft,
                  onDragging: _setDragging,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
