import 'package:bookserver/data/time_log.dart';
import 'package:material_ui/material_ui.dart';

/// The app's [TimeLog] for the widgets below; none where no time is measured.
class TimeLogScope extends InheritedWidget {
  const TimeLogScope({super.key, required this.log, required super.child});

  final TimeLog? log;

  /// The log above [context], if there is one; it never changes, so nothing rebuilds for it.
  static TimeLog? read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<TimeLogScope>()?.log;

  @override
  bool updateShouldNotify(TimeLogScope oldWidget) => log != oldWidget.log;
}
