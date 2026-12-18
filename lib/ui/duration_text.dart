import 'package:bookserver/i18n/catalog.dart';
import 'package:material_ui/material_ui.dart';

/// [duration] as a clock reads it, in whole seconds: `1:23:45`, or `23:45` under an hour.
String durationText(Duration duration) {
  final seconds = duration.isNegative ? 0 : duration.inSeconds;
  final hours = seconds ~/ Duration.secondsPerHour;
  final minutes =
      seconds % Duration.secondsPerHour ~/ Duration.secondsPerMinute;
  String twoDigits(int value) => value.toString().padLeft(2, '0');
  final rest = twoDigits(seconds % Duration.secondsPerMinute);
  return hours > 0 ? '$hours:${twoDigits(minutes)}:$rest' : '$minutes:$rest';
}

/// How long a movie, an episode or an audio book runs, to the nearest minute: `42 min`, or
/// `1 h 52 min` from an hour.
String lengthText(BuildContext context, Duration length) {
  final minutes = (length.inSeconds / Duration.secondsPerMinute).round();
  return minutes < Duration.minutesPerHour
      ? context.t('media.length_minutes', {'minutes': minutes})
      : context.t('media.length_hours', {
          'hours': minutes ~/ Duration.minutesPerHour,
          'minutes': minutes % Duration.minutesPerHour,
        });
}
