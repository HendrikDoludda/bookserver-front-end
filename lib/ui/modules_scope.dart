import 'package:bookserver/data/modules_controller.dart';
import 'package:material_ui/material_ui.dart';

/// The app's [ModulesController] for the widgets below: they ask whether a module is on, and
/// rebuild when that changes.
class ModulesScope extends InheritedNotifier<ModulesController> {
  const ModulesScope({
    super.key,
    required ModulesController controller,
    required super.child,
  }) : super(notifier: controller);

  static ModulesController of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<ModulesScope>();
    if (scope == null) {
      throw FlutterError('No ModulesScope above this widget.');
    }
    return scope.notifier!;
  }

  /// The controller without rebuilding when it changes: for callbacks.
  static ModulesController read(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<ModulesScope>();
    if (scope == null) {
      throw FlutterError('No ModulesScope above this widget.');
    }
    return scope.notifier!;
  }
}
