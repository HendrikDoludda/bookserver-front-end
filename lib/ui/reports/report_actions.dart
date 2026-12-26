import 'dart:typed_data';

import 'package:bookserver/data/reports_api.dart';
import 'package:bookserver/data/reports_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/manage/confirm_delete.dart';
import 'package:bookserver/ui/name_dialog.dart';
import 'package:file_picker/file_picker.dart';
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

/// How to go on with a download while the document has unsaved changes.
enum UnsavedDownload { save, without }

/// Asks whether to save before a download; null when cancelled.
Future<UnsavedDownload?> askUnsavedDownload(BuildContext context) =>
    showDialog<UnsavedDownload>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.t('reports.download_question')),
        content: Text(context.t('reports.download_explanation')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(context.t('manage.cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(UnsavedDownload.without),
            child: Text(context.t('reports.download_unsaved')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(UnsavedDownload.save),
            child: Text(context.t('reports.download_save')),
          ),
        ],
      ),
    );

/// Saves the file of [report], a Word, Excel or PowerPoint one, where the user chooses on the
/// device, and says what came of it; nothing when they close the system's dialog.
Future<void> downloadReport(
  BuildContext context,
  ReportsController reports,
  ReportSummary report,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final catalog = CatalogScope.of(context);
  void say(String key) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(catalog.text(key))));

  final Uint8List bytes;
  try {
    bytes = await reports.file(report.id);
  } on Exception catch (error) {
    say(errorTextKey(error, catalog));
    return;
  }
  // The screen was left meanwhile: a dialog out of nowhere would only confuse.
  if (!context.mounted) {
    return;
  }
  try {
    final saved = await FilePicker.saveFile(
      fileName: (report.file ?? report.title).split('/').last,
      bytes: bytes,
    );
    if (saved != null) {
      say('reports.download_done');
    }
  } on Exception {
    say('reports.download_not_written');
  }
}
