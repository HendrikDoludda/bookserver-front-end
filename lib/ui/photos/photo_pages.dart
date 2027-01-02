import 'dart:async';
import 'dart:math' as math;

import 'package:bookserver/data/photo_items.dart';
import 'package:flutter/foundation.dart';

/// A list of photos too long to load whole: its [head], which counts them, and those that were on
/// screen, loaded a page at a time. Loads everything again when the photos no longer match the
/// head, as after a scan.
abstract class PhotoPages<H extends Object> extends ChangeNotifier {
  PhotoPages({required this.loadHead, required this.loadPhotos});

  static const pageSize = 200;

  /// The least time between two loads of everything that a mismatch starts.
  static const reloadGap = Duration(seconds: 10);

  /// How long a page that didn't load waits for its next try.
  static const retryAfter = Duration(seconds: 5);

  final Future<H> Function() loadHead;
  final Future<List<SourcePhoto>> Function(int offset, int limit) loadPhotos;

  H? _head;
  Exception? _error;
  var _loading = false;

  /// Counts the loads of everything: an answer to a request from before the last is dropped.
  var _generation = 0;

  final _pages = <int, List<SourcePhoto>>{};

  /// The pages from before the last load of everything, shown until the new ones are in.
  var _before = const <int, List<SourcePhoto>>{};

  /// The pages in, on their way, or waiting for their next try.
  final _asked = <int>{};
  final _failed = <int>{};

  ({int first, int last})? _wanted;
  Timer? _retry;
  Timer? _reload;
  DateTime? _reloadedAt;

  /// The counts the photos last failed to match; the same counts again start no further load.
  List<Object>? _mismatched;
  var _disposed = false;

  /// What the list counts and names, once loaded.
  H? get head => _head;

  /// How many photos the list holds; 0 before the [head] is in.
  int get count => switch (_head) {
    final head? => countIn(head),
    null => 0,
  };

  /// How many photos [head] says the list holds.
  @protected
  int countIn(H head);

  /// The counts in [head] that the photos are held against: the same ones again mean that loading
  /// everything once more is no use.
  @protected
  List<Object> countsOf(H head) => [countIn(head)];

  /// Whether [photos], the page from [offset] on, are what [head] promises there.
  @protected
  bool matches(H head, int offset, List<SourcePhoto> photos) =>
      photos.length == (countIn(head) - offset).clamp(0, pageSize);

  /// Why the head didn't load.
  Exception? get error => _error;

  /// Whether the head is being loaded.
  bool get loading => _loading;

  /// The photo at [index] in the whole list, once its page is in.
  SourcePhoto? photoAt(int index) {
    final (page, at) = (index ~/ pageSize, index % pageSize);
    final photos = _pages[page] ?? _before[page];
    return photos == null || at >= photos.length ? null : photos[at];
  }

  /// Where the photo [key] is in the list now, looked for around [near]; -1 when it isn't there, null
  /// while the pages it may be on, asked for here, aren't all in.
  int? find(String key, {required int near}) {
    if (_head == null) {
      return null;
    }
    final lastPage = (count - 1) ~/ pageSize;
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
      final at = photos.indexWhere((photo) => photo.key == key);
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

  /// Loads the head, then the photos wanted last.
  Future<void> load() => _load(quiet: false);

  /// Loads another list in this one's place, such as one filtered: nothing of this one shows while
  /// it loads.
  Future<void> startOver() {
    _head = null;
    _error = null;
    _wanted = null;
    _mismatched = null;
    _before = const {};
    _pages.clear();
    _asked.clear();
    _failed.clear();
    return load();
  }

  /// [quiet], a failure leaves everything as it is.
  Future<void> _load({required bool quiet}) async {
    final generation = ++_generation;
    _retry?.cancel();
    _reload?.cancel();
    _reload = null;
    _loading = true;
    _notify();
    try {
      final head = await loadHead();
      if (_disposed || generation != _generation) {
        return;
      }
      _head = head;
      _error = null;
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
    if (_disposed || _loading || _head == null) {
      return;
    }
    final end = last.clamp(-1, count - 1);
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
      if (_head case final head? when !matches(head, page * pageSize, photos)) {
        _reloadSoon(head);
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

  void _reloadSoon(H head) {
    final counts = countsOf(head);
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
