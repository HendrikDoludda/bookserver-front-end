/// How a pass ended; null for an end this app doesn't know.
enum OnlinePassOutcome {
  completed('completed'),

  /// The online source failed five lookups in a row.
  providerUnavailable('provider_unavailable'),
  failed('failed');

  const OnlinePassOutcome(this.serverName);

  final String serverName;
}

/// How far a pass got: of [all], how many took an entry's details, found none or several, or
/// couldn't be looked up.
class OnlinePassProgress {
  const OnlinePassProgress({
    required this.all,
    required this.matched,
    required this.unmatched,
    required this.failed,
  });

  final int all;
  final int matched;
  final int unmatched;
  final int failed;

  int get done => matched + unmatched + failed;
}

/// A module's pass over all it can look up at its online source: the one that runs, and the last
/// that ended, since the server started.
class OnlinePassStatus {
  const OnlinePassStatus({
    required this.running,
    required this.last,
    this.outcome,
  });

  /// Reads a module's answer, which names what it counts [counted], such as `albums`.
  factory OnlinePassStatus.fromJson(Object? json, {required String counted}) =>
      switch (json) {
        {'current': final Object? current, 'last': final Object? last} =>
          OnlinePassStatus(
            running: current == null ? null : _progress(current, counted),
            last: last == null ? null : _progress(last, counted),
            outcome: switch (last) {
              {'outcome': final String outcome} =>
                OnlinePassOutcome.values
                    .where((one) => one.serverName == outcome)
                    .firstOrNull,
              _ => null,
            },
          ),
        _ => throw const FormatException('Not a pass\'s status.'),
      };

  final OnlinePassProgress? running;
  final OnlinePassProgress? last;

  /// How [last] ended.
  final OnlinePassOutcome? outcome;

  static OnlinePassProgress _progress(Object json, String counted) =>
      switch (json) {
        {
          'matched': final int matched,
          'unmatched': final int unmatched,
          'failed': final int failed,
        } =>
          OnlinePassProgress(
            all: switch (json[counted]) {
              final int all => all,
              _ => throw const FormatException('Not a pass\'s progress.'),
            },
            matched: matched,
            unmatched: unmatched,
            failed: failed,
          ),
        _ => throw const FormatException('Not a pass\'s progress.'),
      };
}
