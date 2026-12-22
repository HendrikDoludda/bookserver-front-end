import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/json_file.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/data/statistics_api.dart';

/// What time is spent with: a book, read or listened to, or a track of music.
enum TimedKind { book, track }

typedef TimedItem = ({TimedKind kind, int id});

/// The time the user spent reading and listening on this device, waiting until the server has it.
/// Each stretch goes out at once; one the server can't be reached for stays on the device, for the
/// account it was spent with, and goes with the next [send].
class TimeLog {
  TimeLog({
    required this._session,
    required this._account,
    JsonFile? file,
    this.now = DateTime.now,
  }) : _file = file ?? JsonFile('time_log.json');

  /// The most stretches kept for an account: more than a year of daily use without the server.
  static const _mostKept = 20000;

  final SessionController _session;
  final AccountController _account;
  final JsonFile _file;
  final DateTime Function() now;

  /// The account last named by each server, for a start without it.
  final _accounts = <String, int>{};

  /// What waits, by its account's [_keyOf].
  final _waiting = <String, List<_Entry>>{};

  /// What was spent before the server or the device named the account.
  final _unnamed = <_Entry>[];

  /// The account signed in, or the last one: a reader the sign-out closes still counts for it.
  String? _owner;
  var _signedIn = false;
  Future<void>? _sending;
  final _random = math.Random.secure();

  /// Reads what waits on the device, and follows the session and the account from now on.
  Future<void> load() async {
    await _file.read((json) {
      final (accounts, waiting) = _parse(json);
      _accounts.addAll(accounts);
      _waiting.addAll(waiting);
    });
    _session.addListener(_follow);
    _account.addListener(_follow);
    _follow();
  }

  void dispose() {
    _session.removeListener(_follow);
    _account.removeListener(_follow);
  }

  /// Keeps [time] spent with [item] from [start] on, and sends it; under a second is nothing.
  void add(TimedItem item, DateTime start, Duration time) {
    if (time.inSeconds < 1) {
      return;
    }
    final entry = _Entry(
      item.kind,
      TimeSpent(
        id: [
          for (var i = 0; i < 16; i++)
            _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
        ].join(),
        itemId: item.id,
        startedAt: start.millisecondsSinceEpoch ~/ 1000,
        seconds: math.min(time.inSeconds, Duration.secondsPerDay),
        utcOffset: start.timeZoneOffset.inMinutes,
      ),
    );
    final owner = _owner;
    if (owner == null) {
      if (_session.stage is LoggedIn) {
        _unnamed.add(entry);
      }
      return;
    }
    _keep(owner, [entry]);
    unawaited(send());
  }

  /// Sends what waits for the account signed in, until the server can't be reached.
  Future<void> send() =>
      _sending ??= _sendAll().whenComplete(() => _sending = null);

  Future<void> _sendAll() async {
    for (final kind in TimedKind.values) {
      while (true) {
        final owner = _owner;
        if (owner == null || _session.stage is! LoggedIn) {
          return;
        }
        final batch = [
          for (final entry in _waiting[owner] ?? const <_Entry>[])
            if (entry.kind == kind) entry,
        ].take(StatisticsApi.mostSessions).toList();
        if (batch.isEmpty) {
          break;
        }
        try {
          await _session.authorized((api, token) {
            final statistics = StatisticsApi(api);
            final sessions = [for (final entry in batch) entry.time];
            return switch (kind) {
              TimedKind.book => statistics.addReading(token, sessions),
              TimedKind.track => statistics.addListening(token, sessions),
            };
          });
        } on ConnectionException {
          return;
        } on SessionEndedException {
          return;
        } on ApiException catch (refusal) {
          if (refusal.status != 400) {
            // Such as a module switched off: it takes them once it is on again.
            break;
          }
          // Refused for good: nothing would ever take them.
        } on Exception {
          break;
        }
        _waiting[owner]?.removeWhere(batch.contains);
        _write();
      }
    }
  }

  void _follow() {
    switch (_session.stage) {
      case LoggedIn(:final server):
        final address = server.toString();
        final named = _account.account?.id;
        if (named != null && _accounts[address] != named) {
          _accounts[address] = named;
          _write();
        }
        final id = named ?? _accounts[address];
        final owner = id == null ? null : _keyOf(address, id);
        if (owner == _owner && _signedIn) {
          return;
        }
        _signedIn = true;
        _owner = owner;
        if (owner != null) {
          _keep(owner, _unnamed);
          _unnamed.clear();
          unawaited(send());
        }
      case LoggedOut(:final server):
        _signedIn = false;
        // A session that ends takes the device's word for the account with it.
        if (_accounts.remove(server.toString()) != null) {
          _write();
        }
        _unnamed.clear();
      case NeedsServer() || UpdateNeeded():
        _signedIn = false;
    }
  }

  void _keep(String owner, List<_Entry> entries) {
    if (entries.isEmpty) {
      return;
    }
    final waiting = _waiting.putIfAbsent(owner, () => [])..addAll(entries);
    if (waiting.length > _mostKept) {
      waiting.removeRange(0, waiting.length - _mostKept);
    }
    _write();
  }

  void _write() => unawaited(
    _file
        .write({
          'accounts': _accounts,
          'waiting': {
            for (final MapEntry(:key, :value) in _waiting.entries)
              if (value.isNotEmpty)
                key: [for (final entry in value) entry.toJson()],
          },
        })
        // The next write holds everything again.
        .catchError(
          (Object _) {},
          test: (error) => error is FileSystemException,
        ),
  );

  static String _keyOf(String address, int userId) => '$userId@$address';

  static (Map<String, int>, Map<String, List<_Entry>>) _parse(Object? json) {
    if (json case {
      'accounts': final Map<String, Object?> accounts,
      'waiting': final Map<String, Object?> waiting,
    }) {
      return (
        {
          for (final MapEntry(:key, :value) in accounts.entries)
            if (value is int) key: value,
        },
        {
          for (final MapEntry(:key, :value) in waiting.entries)
            if (value is List<Object?>)
              key: [for (final entry in value) _Entry.fromJson(entry)],
        },
      );
    }
    throw const FormatException('Not a time log.');
  }
}

class _Entry {
  const _Entry(this.kind, this.time);

  /// [toJson]'s output; a [FormatException] for anything else.
  factory _Entry.fromJson(Object? json) => switch (json) {
    {
      'kind': final String kind,
      'id': final String id,
      'item': final int item,
      'started_at': final int startedAt,
      'seconds': final int seconds,
      'utc_offset': final int utcOffset,
    }
        when TimedKind.values.any((one) => one.name == kind) =>
      _Entry(
        TimedKind.values.byName(kind),
        TimeSpent(
          id: id,
          itemId: item,
          startedAt: startedAt,
          seconds: seconds,
          utcOffset: utcOffset,
        ),
      ),
    _ => throw const FormatException('Not a stretch of time.'),
  };

  final TimedKind kind;
  final TimeSpent time;

  Object? toJson() => {
    'kind': kind.name,
    'id': time.id,
    'item': time.itemId,
    'started_at': time.startedAt,
    'seconds': time.seconds,
    'utc_offset': time.utcOffset,
  };
}

/// How long time runs before it is handed to the [TimeLog]: what an app killed loses at most.
const longestStretch = Duration(minutes: 10);

/// Measures the time a reader is used: from a book on screen, while the user moves in it. After
/// [idleAfter] without a move it stops, at the last one.
class ReadingTime {
  ReadingTime(this._log);

  static const idleAfter = Duration(minutes: 5);
  static const _checkEvery = Duration(minutes: 1);

  final TimeLog _log;
  int? _bookId;
  var _hidden = false;

  /// Where the time not yet handed over starts; null while none runs.
  DateTime? _start;
  late DateTime _lastMove;
  Timer? _checks;

  /// The book [bookId] is on screen.
  void shown(int bookId) {
    if (bookId != _bookId) {
      closed();
      _bookId = bookId;
    }
    moved();
  }

  /// The user turned a page, scrolled, tapped or pressed a key.
  void moved() {
    if (_bookId == null || _hidden) {
      return;
    }
    _stopIfIdle();
    _lastMove = _log.now();
    _start ??= _lastMove;
    _checks ??= Timer.periodic(_checkEvery, (_) => _check());
  }

  /// The app left the screen.
  void hidden() {
    _stop();
    _hidden = true;
  }

  /// The app is back on screen.
  void visible() {
    _hidden = false;
    moved();
  }

  /// The book closed.
  void closed() {
    _stop();
    _bookId = null;
  }

  void _check() {
    _stopIfIdle();
    final start = _start;
    if (start != null && _log.now().difference(start) >= longestStretch) {
      // Up to the last move alone: what follows it may yet turn out idle.
      _handOver(_lastMove);
      _start = _lastMove;
    }
  }

  void _stopIfIdle() {
    if (_start != null && _log.now().difference(_lastMove) >= idleAfter) {
      _end(_lastMove);
    }
  }

  void _stop() {
    _stopIfIdle();
    if (_start != null) {
      _end(_log.now());
    }
  }

  void _end(DateTime at) {
    _handOver(at);
    _start = null;
    _checks?.cancel();
    _checks = null;
  }

  void _handOver(DateTime end) {
    if ((_start, _bookId) case (final start?, final id?)) {
      _log.add((kind: TimedKind.book, id: id), start, end.difference(start));
    }
  }
}

/// Measures the time an audio book or a track plays, in real time at any speed.
class ListeningTime {
  ListeningTime(this._log);

  final TimeLog _log;
  TimedItem? _item;
  late DateTime _start;
  Timer? _cuts;

  /// [item] plays now; null while nothing does.
  void playing(TimedItem? item) {
    if (item == _item) {
      return;
    }
    _handOver();
    _cuts?.cancel();
    _cuts = null;
    _item = item;
    if (item != null) {
      _start = _log.now();
      _cuts = Timer.periodic(longestStretch, (_) => _handOver());
    }
  }

  void _handOver() {
    if (_item case final item?) {
      final now = _log.now();
      _log.add(item, _start, now.difference(_start));
      _start = now;
    }
  }
}
