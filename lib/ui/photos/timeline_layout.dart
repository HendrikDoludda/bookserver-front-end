import 'dart:math' as math;

import 'package:bookserver/data/photos_api.dart';
import 'package:flutter/rendering.dart';

/// How many square tiles, none wider than [maxTileWidth], lie side by side in [width] with [gap]
/// between them.
int tileColumns(double width, double maxTileWidth, double gap) =>
    math.max(1, ((width + gap) / (maxTileWidth + gap)).ceil());

/// Where the headings and the square photo tiles of a timeline lie, known from its months' counts
/// alone. Its children are each month's heading followed by that month's photos.
class TimelineLayout extends SliverGridLayout {
  /// Months without photos must be left out of [months].
  TimelineLayout({
    required this.months,
    required this.width,
    required double maxTileWidth,
    required this.gap,
    required this.headingHeight,
    this.rightToLeft = false,
  }) : columns = tileColumns(width, maxTileWidth, gap) {
    tile = math.max(0, (width - gap * (columns - 1)) / columns);
    var photos = 0;
    var top = 0.0;
    for (final month in months) {
      _firstPhotos.add(photos);
      _tops.add(top);
      photos += month.count;
      top += headingHeight + _rowsOf(month.count) * _stride;
    }
    photoCount = photos;
    height = top;
  }

  final List<PhotoMonth> months;
  final double width;
  final double gap;
  final double headingHeight;
  final bool rightToLeft;
  final int columns;

  /// A tile's side.
  late final double tile;
  late final int photoCount;

  /// The whole timeline's height.
  late final double height;

  /// Each month's first photo, as an index into the whole list, and where its heading starts.
  final _firstPhotos = <int>[];
  final _tops = <double>[];

  int get childCount => photoCount + months.length;

  double get _stride => tile + gap;

  int _rowsOf(int count) => (count / columns).ceil();

  /// The month [at] lies in: the last whose value in [starts] is no greater.
  static int _find(List<num> starts, num at) {
    var low = 0;
    var high = starts.length - 1;
    while (low < high) {
      final middle = (low + high + 1) ~/ 2;
      if (starts[middle] <= at) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    return low;
  }

  /// The month on screen at [offset].
  int monthAt(double offset) => _find(_tops, offset);

  /// Where the heading of the month at index [month] starts.
  double topOf(int month) => _tops[month];

  /// Where the photo at [photo] in the whole list lies.
  SliverGridGeometry placeOf(int photo) =>
      getGeometryForChildIndex(photo + monthOfPhoto(photo) + 1);

  /// The month the photo at [photo] in the whole list lies under.
  int monthOfPhoto(int photo) => _find(_firstPhotos, photo);

  /// The heading's month, or the photo's index in the whole list, that child [index] shows.
  ({int month, int? photo}) childAt(int index) {
    // Month m's heading is child `_firstPhotos[m] + m`.
    var low = 0;
    var high = months.length - 1;
    while (low < high) {
      final middle = (low + high + 1) ~/ 2;
      if (_firstPhotos[middle] + middle <= index) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    return (
      month: low,
      photo: index == _firstPhotos[low] + low ? null : index - low - 1,
    );
  }

  /// The row of the month at index [month] that [offset] lies in, from 0; null in its heading.
  int? _rowAt(int month, double offset) {
    final inRows = offset - _tops[month] - headingHeight;
    return inRows < 0
        ? null
        : math.min(inRows ~/ _stride, _rowsOf(months[month].count) - 1);
  }

  @override
  int getMinChildIndexForScrollOffset(double scrollOffset) {
    if (months.isEmpty) {
      return 0;
    }
    final month = monthAt(scrollOffset);
    final heading = _firstPhotos[month] + month;
    return switch (_rowAt(month, scrollOffset)) {
      null => heading,
      final row => heading + 1 + row * columns,
    };
  }

  @override
  int getMaxChildIndexForScrollOffset(double scrollOffset) {
    if (months.isEmpty) {
      return 0;
    }
    final month = monthAt(scrollOffset);
    final heading = _firstPhotos[month] + month;
    return switch (_rowAt(month, scrollOffset)) {
      null => heading,
      final row => heading + math.min(months[month].count, (row + 1) * columns),
    };
  }

  @override
  SliverGridGeometry getGeometryForChildIndex(int index) {
    final (:month, :photo) = childAt(index);
    if (photo == null) {
      return SliverGridGeometry(
        scrollOffset: _tops[month],
        crossAxisOffset: 0,
        mainAxisExtent: headingHeight,
        crossAxisExtent: width,
      );
    }
    final inMonth = photo - _firstPhotos[month];
    final column = inMonth % columns;
    return SliverGridGeometry(
      scrollOffset:
          _tops[month] + headingHeight + (inMonth ~/ columns) * _stride,
      crossAxisOffset: (rightToLeft ? columns - 1 - column : column) * _stride,
      mainAxisExtent: tile,
      crossAxisExtent: tile,
    );
  }

  @override
  double computeMaxScrollOffset(int childCount) => height;

  /// The first and the last photo between [top] and [bottom], as indexes into the whole list; null
  /// without any.
  ({int first, int last})? photosBetween(double top, double bottom) {
    if (photoCount == 0) {
      return null;
    }
    // A heading stands for the photo after it at the top, and for the one before it at the bottom.
    final from = childAt(getMinChildIndexForScrollOffset(math.max(0, top)));
    final to = childAt(getMaxChildIndexForScrollOffset(math.max(0, bottom)));
    final first = from.photo ?? _firstPhotos[from.month];
    final last = to.photo ?? _firstPhotos[to.month] - 1;
    return (first: first, last: math.max(first, last));
  }

  /// Where in this timeline lies what [old] shows at [offset]: the same photo of the same month at
  /// the top, or the nearest month's when that one is gone.
  double offsetFrom(TimelineLayout old, double offset) {
    if (offset <= 0 || months.isEmpty || old.months.isEmpty) {
      return 0;
    }
    final oldMonth = old.monthAt(offset);
    final date = old.months[oldMonth].month;
    final month = months.indexWhere((one) => !one.month.isAfter(date));
    if (month < 0) {
      return _tops.last;
    }
    final row = old._rowAt(oldMonth, offset);
    if (months[month].month != date) {
      return _tops[month];
    }
    if (row == null) {
      return _tops[month] + (offset - old._tops[oldMonth]);
    }
    final photo = math.min(row * old.columns, months[month].count - 1);
    final past =
        (offset - old._tops[oldMonth] - old.headingHeight - row * old._stride) /
        old._stride;
    return _tops[month] +
        headingHeight +
        (photo ~/ columns + past.clamp(0, 1)) * _stride;
  }
}

/// Hands a grid its [layout], worked out beforehand.
class TimelineGridDelegate extends SliverGridDelegate {
  const TimelineGridDelegate(this.layout);

  final TimelineLayout layout;

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) => layout;

  @override
  bool shouldRelayout(TimelineGridDelegate oldDelegate) =>
      !identical(oldDelegate.layout, layout);
}
