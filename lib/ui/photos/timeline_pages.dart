import 'dart:async';
import 'dart:math' as math;

import 'package:bookserver/data/photos_api.dart';
import 'package:flutter/foundation.dart';

/// A photo library's months, and those of its photos that were on screen, loaded a page at a time.
/// Loads everything again when the photos no longer match the months, as after a scan.
class TimelinePages extends ChangeNotifier {
  TimelinePages({required this.loadMonths, required this.loadPhotos});

  static const pageSize = 200;

  /// The least time between two loads of everything that a mismatch starts.
  static const reloadGap = Duration(seconds: 10);

  /// How long a page that didn't load waits for its next try.
  static const retryAfter = Duration(seconds: 5);

  final Future<PhotoMonths> Function() loadMonths;
  final Future<List<Photo>> Function(int offset, int limit) loadPhotos;

  PhotoMonths? _months;
  Exception? _error;
  var _loading = false;

  /// Counts the loads of everything: an answer to a request from before the last is dropped.
  var _generation = 0;

  final _pages = <int, List<Photo>>{};

  /// The pages from before the last load of everything, shown until the new ones are in.
  var _before = const <int, List<Photo>>{};

  /// The pages in, on their way, or waiting for their next try.
  final _asked = <int>{};
  final _failed = <int>{};

  /// Each month's first photo, as an index into the whole list.
  var _starts = const <int>[];

  ({int first, int last})? _wanted;
  Timer? _retry;
  Timer? _reload;
  DateTime? _reloadedAt;

  /// The counts the photos last failed to match; the same counts again start no further load.
  List<(DateTime, int)>? _mismatched;
  var _disposed = false;

  PhotoMonths? get months => _months;

  /// Why the months didn't load.
  Exception? get error => _error;

  /// Whether the months are being loaded.
  bool get loading => _loading;

  /// The photo at [index] in the whole list, once its page is in.
  Photo? photoAt(int index) {
    final (page, at) = (index ~/ pageSize, index % pageSize);
    final photos = _pages[page] ?? _before[page];
    return photos == null || at >= photos.length ? null : photos[at];
  }

  /// Where photo [id] is in the list now, looked for around [near]; -1 when it isn't there, null
  /// while the pages it may be on, asked for here, aren't all in.
  int? find(int id, {required int near}) {
    final months = _months;
    if (months == null) {
      return null;
    }
    final lastPage = (months.listedCount - 1) ~/ pageSize;
    final middle = near ~/ pageSize;
    var complete = true;
    for (final page in [middle, middle - 1, middle + 1]) {
      if (page < 0 || page > lastPage) {
        continue;
      }
      final photos = _pages[page];
      if (photos == null) {
        complete = false;
        continue;
      }
      final at = photos.indexWhere((photo) => photo.id == id);
      if (at >= 0) {
        return page * pageSize + at;
      }
    }
    if (complete) {
      return -1;
    }
    want(math.max(0, near - pageSize), near + pageSize);
    return null;
  }

  /// Loads the months, then the photos wanted last.
  Future<void> load() => _load(quiet: false);

  /// [quiet], a failure leaves everything as it is.
  Future<void> _load({required bool quiet}) async {
    final generation = ++_generation;
    _retry?.cancel();
    _reload?.cancel();
    _reload = null;
    _loading = true;
    _notify();
    try {
      final months = await loadMonths();
      if (_disposed || generation != _generation) {
        return;
      }
      _months = months;
      _error = null;
      var start = 0;
      _starts = [
        for (final month in months.months) (start += month.count) - month.count,
      ];
      _before = {..._before, ..._pages};
      _pages.clear();
      _asked.clear();
      _failed.clear();
    } on Exception catch (error) {
      if (_disposed || generation != _generation) {
        return;
      }
      if (quiet) {
        _mismatched = null;
      } else {
        _error = error;
      }
      // The answers still on their way are dropped, so their pages must be asked for again.
      _asked.retainAll(_pages.keys);
      _failed.clear();
    }
    _loading = false;
    _notify();
    if (_wanted case final wanted? when _error == null) {
      want(wanted.first, wanted.last);
    }
  }

  /// Loads the pages that hold the photos from [first] to [last] and aren't in yet.
  void want(int first, int last) {
    _wanted = (first: first, last: last);
    final months = _months;
    if (_disposed || _loading || months == null) {
      return;
    }
    final end = last.clamp(-1, months.listedCount - 1);
    for (var page = first ~/ pageSize; page * pageSize <= end; page++) {
      if (!_pages.containsKey(page) && _asked.add(page)) {
        unawaited(_loadPage(page));
      }
    }
  }

  Future<void> _loadPage(int page) async {
    final generation = _generation;
    try {
      final photos = await loadPhotos(page * pageSize, pageSize);
      if (_disposed || generation != _generation) {
        return;
      }
      _pages[page] = photos;
      _notify();
      if (!_matches(page, photos)) {
        _reloadSoon();
      }
    } on Exception {
      if (_disposed || generation != _generation) {
        return;
      }
      _failed.add(page);
      if (_retry?.isActive ?? false) {
        return;
      }
      _retry = Timer(retryAfter, () {
        _asked.removeAll(_failed);
        _failed.clear();
        if (_wanted case final wanted?) {
          want(wanted.first, wanted.last);
        }
      });
    }
  }

  /// Whether [photos] are as many as the months promise [page], each under its own month.
  bool _matches(int page, List<Photo> photos) {
    final months = _months!;
    final offset = page * pageSize;
    if (photos.length != (months.listedCount - offset).clamp(0, pageSize)) {
      return false;
    }
    var month = 0;
    for (final (at, photo) in photos.indexed) {
      while (month + 1 < _starts.length && _starts[month + 1] <= offset + at) {
        month++;
      }
      final expected = months.months[month].month;
      if (photo.takenAt.year != expected.year ||
          photo.takenAt.month != expected.month) {
        return false;
      }
    }
    return true;
  }

  void _reloadSoon() {
    final counts = [
      for (final month in _months!.months) (month.month, month.count),
    ];
    if (_reload != null || listEquals(counts, _mismatched)) {
      return;
    }
    _mismatched = counts;
    final last = _reloadedAt;
    final now = DateTime.now();
    final wait = last == null
        ? Duration.zero
        : reloadGap - now.difference(last);
    _reload = Timer(wait.isNegative ? Duration.zero : wait, () {
      _reloadedAt = DateTime.now();
      unawaited(_load(quiet: true));
    });
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _retry?.cancel();
    _reload?.cancel();
    super.dispose();
  }
}
