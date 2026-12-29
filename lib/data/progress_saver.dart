import 'dart:async';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/audiobook_source.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/session_controller.dart';

/// Saves a reader's place in the book [bookId] — or the audio book player's: once it rests for
/// [rest], at once the first time the book's end is reached, and what still waits when asked to
/// ([saveNow]) or when the reader closes. With [local], each place is also kept there as reached
/// and when.
class ProgressSaver implements PlaceKeeper {
  ProgressSaver({
    required this.session,
    required this.bookId,
    required Place opening,
    required this._restarting,
    this.rest = const Duration(seconds: 2),
    this.local,
    this._clock = DateTime.now,
  }) : _last = opening;

  final SessionController session;
  final int bookId;
  final Duration rest;
  final LocalProgress? local;
  final DateTime Function() _clock;

  /// The place on screen: the reader's own report of the place it opened at is no move.
  Place _last;

  /// The book was finished and opened at its start: its first move reads it again, and unmarks it.
  bool _restarting;

  /// The unmarking of a book started again isn't known to have reached the server: the finish that
  /// follows says so itself.
  var _startedAgain = false;

  var _ended = false;
  Place? _waiting;

  /// When the reader reached [_waiting].
  DateTime? _waitingSince;
  Timer? _timer;

  /// The reader moved to [position] of [total]: saved once it rests there.
  @override
  void moved(int position, int total) {
    final place = (position: position, total: total);
    if (place == _last) {
      return;
    }
    _last = _waiting = place;
    _waitingSince = _clock();
    _timer?.cancel();
    _timer = Timer(rest, _flush);
  }

  /// The book's end is on screen at [position] of [total]: the first time, saved at once and
  /// marked finished; after that, a move.
  @override
  void ended(int position, int total) {
    if (_ended) {
      moved(position, total);
      return;
    }
    _ended = true;
    _restarting = false;
    _timer?.cancel();
    _waiting = null;
    _last = (position: position, total: total);
    unawaited(_send(_last, _clock(), finished: true));
  }

  /// A page reader shows page [index] of [count]: the last page is the book's end.
  void pageShown(int index, int count) =>
      index == count - 1 ? ended(index, count) : moved(index, count);

  /// Sends a place still waiting, at once, without waiting for it to rest.
  @override
  void saveNow() {
    _timer?.cancel();
    _flush();
  }

  /// Sends a place still waiting, at once: the reader closes.
  @override
  void close() => saveNow();

  void _flush() {
    final place = _waiting;
    final reached = _waitingSince;
    if (place == null || reached == null) {
      return;
    }
    _waiting = null;
    final unmark = _restarting;
    _restarting = false;
    _startedAgain = _startedAgain || unmark;
    unawaited(_send(place, reached, finished: unmark ? false : null));
  }

  /// Sends [place], reached at [at], without that moment: the server takes it as now, so a clock
  /// running behind never loses a place read just now.
  Future<void> _send(Place place, DateTime at, {bool? finished}) async {
    final local = this.local;
    final (finished: mark, restarted: keptRestart) =
        local?.reached(bookId, place, finished: finished, at: at) ??
        (finished: finished, restarted: false);
    final finishes = mark == true;
    final restarted = finishes && (_startedAgain || keptRestart);
    try {
      await session.authorized(
        (api, sessionToken) => BrowseApi(api).saveProgress(
          bookId,
          sessionToken,
          place: place,
          finished: mark,
          utcOffset: finishes ? at.timeZoneOffset.inMinutes : null,
          restarted: restarted,
        ),
      );
      if (mark != null) {
        _startedAgain = false;
      }
    } on ConnectionException {
      // It waits in [local] for the server to answer again.
      return;
    } on SessionEndedException {
      // It waits in [local] for the same account's next sign-in.
      return;
    } on Exception {
      // Dropped: the reader has nothing to show for it, and the next save carries the newer place.
    }
    local?.settled(bookId, at);
  }
}
