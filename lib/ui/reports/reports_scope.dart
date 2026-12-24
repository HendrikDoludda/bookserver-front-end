import 'package:bookserver/data/reports_controller.dart';
import 'package:material_ui/material_ui.dart';

/// The app's [ReportsController] for the widgets below; none where the app keeps no reports, as
/// on the web page.
class ReportsScope extends InheritedWidget {
  const ReportsScope({super.key, required this.reports, required super.child});

  final ReportsController? reports;

  /// The controller above [context], if there is one; it never changes, so nothing rebuilds for
  /// it.
  static ReportsController? read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ReportsScope>()?.reports;

  @override
  bool updateShouldNotify(ReportsScope oldWidget) =>
      reports != oldWidget.reports;
}
