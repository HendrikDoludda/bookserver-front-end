import 'package:bookserver/data/reports_api.dart';
import 'package:bookserver/data/reports_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/manage/confirm_delete.dart';
import 'package:bookserver/ui/name_dialog.dart';
import 'package:material_ui/material_ui.dart';

/// Asks for a new title for [report]; answers the renamed one, or null when cancelled.
Future<ReportSummary?> renameReport(
  BuildContext context,
  ReportsController reports,
  ReportSummary report,
) => askName<ReportSummary>(
  context,
  title: context.t('reports.rename'),
  labelKey: 'reports.name',
  name: report.title,
  save: (name) => reports.rename(report.id, name),
);

/// Deletes [report] once the user confirms it, and closes its screen, [context]'s, whatever that
/// asks on leaving.
Future<void> deleteReport(
  BuildContext context,
  ReportsController reports,
  ReportSummary report,
) async {
  final navigator = Navigator.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final catalog = CatalogScope.of(context);
  if (!await confirmDelete(
    context,
    titleKey: 'reports.delete_question',
    explanationKey: report.file == null
        ? 'reports.delete_explanation'
        : 'reports.delete_file_explanation',
    values: {'name': report.title, 'file': ?report.file},
  )) {
    return;
  }
  try {
    await reports.delete(report.id);
    if (context.mounted) {
      navigator.pop();
    }
  } on Exception catch (error) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(catalog.text(errorTextKey(error, catalog)))),
      );
  }
}
