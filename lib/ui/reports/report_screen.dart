import 'dart:async';

import 'package:bookserver/data/report_sync.dart';
import 'package:bookserver/data/report_text.dart';
import 'package:bookserver/data/reports_api.dart';
import 'package:bookserver/data/reports_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/manage/confirm_delete.dart';
import 'package:bookserver/ui/name_dialog.dart';
import 'package:bookserver/ui/notice.dart';
import 'package:bookserver/ui/reports/report_history_screen.dart';
import 'package:bookserver/ui/reports/report_preview.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// A report to write in, saved as it is typed, and other devices' changes as they make them; or
/// its preview. The menu holds its history, and Rename and Delete for
/// who may.
class ReportScreen extends StatefulWidget {
  const ReportScreen({super.key, required this.reports, required this.report});

  final ReportsController reports;
  final ReportSummary report;

  @override
  State<ReportScreen> createState() => _ReportScreenState();
}

enum _Entry { history, rename, delete }

class _ReportScreenState extends State<ReportScreen> {
  final _text = TextEditingController();

  /// Null until the report is open.
  ReportSync? _report;
  Exception? _failure;
  var _preview = false;

  /// A phone may end the app any time once it is off the screen.
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onHide: () => unawaited(_report?.send()));
    unawaited(_open());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    if (_report case final report?) {
      report.removeListener(_reportChanged);
      unawaited(widget.reports.close(report));
    }
    _text.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    setState(() => _failure = null);
    try {
      final report = await widget.reports.open(widget.report.id);
      if (!mounted) {
        await widget.reports.close(report);
        return;
      }
      _text
        ..text = report.text
        ..addListener(_typed);
      report
        ..onCarried = _carry
        ..addListener(_reportChanged);
      setState(() => _report = report);
    } on Exception catch (error) {
      if (mounted) {
        setState(() => _failure = error);
      }
    }
  }

  void _reportChanged() => setState(() {});

  void _typed() {
    // An input method composing a word loses it when the text changes under it.
    _report?.held =
        _text.value.isComposingRangeValid && !_text.value.composing.isCollapsed;
    _report?.write(_text.text);
  }

  /// Shows the text with another device's change in it, the cursor where it was in the user's own
  /// words.
  void _carry(CarriedText carried) {
    final selection = _text.selection;
    _text.value = TextEditingValue(
      text: carried.text,
      selection: selection.isValid
          ? selection.copyWith(
              baseOffset: carried.placeOf(selection.baseOffset),
              extentOffset: carried.placeOf(selection.extentOffset),
            )
          : const TextSelection.collapsed(offset: 0),
    );
  }

  Future<void> _rename(ReportSummary report) => askName<ReportSummary>(
    context,
    title: context.t('reports.rename'),
    labelKey: 'reports.name',
    name: report.title,
    save: (name) => widget.reports.rename(report.id, name),
  );

  Future<void> _delete(ReportSummary report) async {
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
      await widget.reports.delete(report.id);
      if (mounted) {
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

  void _choose(_Entry entry, ReportSync report) {
    switch (entry) {
      case _Entry.history:
        unawaited(
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  ReportHistoryScreen(reports: widget.reports, report: report),
            ),
          ),
        );
      case _Entry.rename:
        unawaited(_rename(report.summary));
      case _Entry.delete:
        unawaited(_delete(report.summary));
    }
  }

  @override
  Widget build(BuildContext context) {
    final report = _report;
    return Scaffold(
      appBar: AppBar(
        title: Text((report?.summary ?? widget.report).title),
        actions: [
          if (report != null) ...[
            IconButton(
              icon: Icon(_preview ? Icons.edit : Icons.visibility),
              tooltip: context.t(_preview ? 'reports.edit' : 'reports.preview'),
              onPressed: () => setState(() => _preview = !_preview),
            ),
            if (!report.deleted)
              PopupMenuButton<_Entry>(
                tooltip: context.t('player.more'),
                onSelected: (entry) => _choose(entry, report),
                itemBuilder: (context) => [
                  for (final (entry, key) in [
                    (_Entry.history, 'reports.history'),
                    // As the list just had it: the device's copy may be older.
                    if (widget.report.canManage) ...const [
                      (_Entry.rename, 'reports.rename'),
                      (_Entry.delete, 'reports.delete'),
                    ],
                  ])
                    PopupMenuItem(value: entry, child: Text(context.t(key))),
                ],
              ),
          ],
        ],
      ),
      body: switch ((report, _failure)) {
        (final report?, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Status(report: report),
            Expanded(
              child: _preview
                  ? ReportPreview(text: report.text)
                  : _editor(context, report),
            ),
          ],
        ),
        (null, final failure?) => Notice(
          text: context.t(errorTextKey(failure, CatalogScope.of(context))),
          color: Theme.of(context).colorScheme.error,
          action: FilledButton.tonal(
            onPressed: () => unawaited(_open()),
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

  Widget _editor(BuildContext context, ReportSync report) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: Widths.reading),
      child: SafeArea(
        top: false,
        child: TextField(
          controller: _text,
          readOnly: report.deleted,
          expands: true,
          maxLines: null,
          textAlignVertical: TextAlignVertical.top,
          keyboardType: TextInputType.multiline,
          textCapitalization: TextCapitalization.sentences,
          inputFormatters: const [_PlainBreaks()],
          decoration: InputDecoration(
            hintText: context.t('reports.hint'),
            hintMaxLines: 3,
            border: InputBorder.none,
            contentPadding: const EdgeInsets.all(Spacing.medium),
          ),
        ),
      ),
    ),
  );
}

/// Whether the server, and the report's file, have what was written, or why not.
class _Status extends StatelessWidget {
  const _Status({required this.report});

  final ReportSync report;

  @override
  Widget build(BuildContext context) {
    final problem = report.problem;
    final fileFailed = report.summary.fileFailed;
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: Spacing.medium,
        vertical: Spacing.small,
      ),
      child: Text(
        context.t(switch (problem) {
          ReportProblem.offline => 'reports.problem_offline',
          ReportProblem.full => 'errors.report_full',
          ReportProblem.lineTooLong => 'reports.problem_line_too_long',
          ReportProblem.refused => 'reports.problem_refused',
          ReportProblem.missing => 'reports.problem_missing',
          ReportProblem.deleted => 'reports.problem_deleted',
          null when report.waiting => 'reports.saving',
          null when fileFailed => 'reports.file_failed',
          null => 'reports.saved',
        }),
        textAlign: TextAlign.center,
        style: theme.textTheme.bodySmall?.copyWith(
          color: problem == null && !fileFailed
              ? theme.colorScheme.onSurfaceVariant
              : theme.colorScheme.error,
        ),
      ),
    );
  }
}

/// Makes every line break pasted in one the report's lines are split at, so that places in the
/// field are places in the report's text.
class _PlainBreaks extends TextInputFormatter {
  const _PlainBreaks();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final text = newValue.text;
    if (!text.contains('\r')) {
      return newValue;
    }
    int place(int offset) =>
        offset < 0 ? offset : withPlainBreaks(text.substring(0, offset)).length;
    return TextEditingValue(
      text: withPlainBreaks(text),
      selection: newValue.selection.copyWith(
        baseOffset: place(newValue.selection.baseOffset),
        extentOffset: place(newValue.selection.extentOffset),
      ),
    );
  }
}
