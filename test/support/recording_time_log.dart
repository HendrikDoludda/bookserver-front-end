import 'package:bookserver/data/time_log.dart';

/// A time log that keeps what it is given in memory, on a clock a test moves with [pass].
class RecordingTimeLog implements TimeLog {
  final added = <(TimedItem, Duration)>[];
  final starts = <DateTime>[];
  var sends = 0;
  var _now = DateTime(2026, 3, 1, 12);

  void pass(Duration time) => _now = _now.add(time);

  @override
  DateTime Function() get now =>
      () => _now;

  @override
  void add(TimedItem item, DateTime start, Duration time) {
    starts.add(start);
    added.add((item, time));
  }

  @override
  Future<void> send() async => sends++;

  @override
  Future<void> load() async {}

  @override
  void dispose() {}
}
