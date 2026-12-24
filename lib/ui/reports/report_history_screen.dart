import 'dart:async';

import 'package:bookserver/data/report_sync.dart';
import 'package:bookserver/data/report_text.dart';
import 'package:bookserver/data/reports_api.dart';
import 'package:bookserver/data/reports_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/date_text.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/manage/confirm_delete.dart';
import 'package:bookserver/ui/notice.dart';
import 'package:bookserver/ui/reports/report_preview.dart';
import 'package:material_ui/material_ui.dart';

/// The versions of [report], the newest first; one opens to be read and restored, after which the
/// history closes.
class ReportHistoryScreen extends StatelessWidget {
  const ReportHistoryScreen({
    super.key,
    required this.reports,
    required this.report,
  });

  final ReportsController reports;
  final ReportSync report;

  Future<List<ReportVersion>> _load() async {
    // What was just typed belongs to the newest version.
    await report.send();
    return reports.versions(report.summary.id);
  }

  Future<void> _open(BuildContext context, ReportVersion version) async {
    final navigator = Navigator.of(context);
    final restored = await navigator.push(
      MaterialPageRoute<bool>(
        builder: (_) =>
            _VersionScreen(reports: reports, report: report, version: version),
      ),
    );
    if ((restored ?? false) && context.mounted) {
      navigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) => ListScreen<ReportVersion>(
    title: context.t('reports.history'),
    emptyKey: 'reports.history_empty',
    reloadKey: 'browse.reload',
    load: _load,
    builder: (context, versions) => ListView.builder(
      padding: MediaQuery.paddingOf(context),
      itemCount: versions.length,
      itemBuilder: (context, index) => ListTile(
        leading: const Icon(Icons.history),
        title: Text(dateTimeText(context, versions[index].createdAt)),
        onTap: () => unawaited(_open(context, versions[index])),
      ),
    ),
  );
}

/// The report as it was at [version], and Restore; it closes with true once that is done.
class _VersionScreen extends StatefulWidget {
  const _VersionScreen({
    required this.reports,
    required this.report,
    required this.version,
  });

  final ReportsController reports;
  final ReportSync report;
  final ReportVersion version;

  @override
  State<_VersionScreen> createState() => _VersionScreenState();
}

class _VersionScreenState extends State<_VersionScreen> {
  String? _text;
  Exception? _failure;
  var _restoring = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() => _failure = null);
    try {
      final lines = await widget.reports.version(
        widget.report.summary.id,
        widget.version.revision,
      );
      if (mounted) {
        setState(() => _text = textOf(lines));
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(() => _failure = error);
      }
    }
  }

  Future<void> _restore() async {
    final messenger = ScaffoldMessenger.of(context);
    final catalog = CatalogScope.of(context);
    if (!await confirmDelete(
      context,
      titleKey: 'reports.restore_question',
      explanationKey: 'reports.restore_explanation',
      confirmKey: 'reports.restore',
      values: {'date': dateTimeText(context, widget.version.createdAt)},
    )) {
      return;
    }
    if (!mounted) {
      return;
    }
    setState(() => _restoring = true);
    try {
      await widget.report.restore(widget.version.revision);
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on Exception catch (error) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(catalog.text(errorTextKey(error, catalog)))),
        );
      if (mounted) {
        setState(() => _restoring = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(dateTimeText(context, widget.version.createdAt)),
      actions: [
        if (_text != null)
          IconButton(
            icon: const Icon(Icons.restore),
            tooltip: context.t('reports.restore'),
            onPressed: _restoring ? null : () => unawaited(_restore()),
          ),
      ],
    ),
    body: switch ((_text, _failure)) {
      (final text?, _) => ReportPreview(text: text),
      (null, final failure?) => Notice(
        text: context.t(errorTextKey(failure, CatalogScope.of(context))),
        color: Theme.of(context).colorScheme.error,
        action: FilledButton.tonal(
          onPressed: () => unawaited(_load()),
          child: Text(context.t('browse.reload')),
        ),
      ),
      (null, null) => const Align(
        alignment: Alignment.topCenter,
        child: LinearProgressIndicator(),
      ),
    },
  );
}
