import 'dart:async';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/reports_api.dart';
import 'package:bookserver/data/reports_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/manage/confirm_delete.dart';
import 'package:bookserver/ui/notice.dart';
import 'package:bookserver/ui/reports/report_actions.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// A Word, Excel or PowerPoint file to edit, saved by Save alone: until then its changes are only on the
/// screen, and leaving asks first. The menu holds Download, and Rename and Delete for who may.
abstract class DocumentScreen extends StatefulWidget {
  const DocumentScreen({
    super.key,
    required this.reports,
    required this.report,
  });

  final ReportsController reports;
  final ReportSummary report;
}

enum _Entry { download, rename, delete }

/// What the screens of all kinds of files share; each kind loads, shows and sends its own.
abstract class DocumentScreenState<
  W extends DocumentScreen,
  D extends OfficeDocument
>
    extends State<W> {
  late var _summary = widget.report;
  var _started = false;

  /// Null until it is open.
  D? _document;

  /// Why it couldn't be opened.
  Exception? _failure;

  /// Why the last save failed.
  Exception? _problem;
  var _unsaved = false;
  var _saving = false;
  var _downloading = false;

  bool get saving => _saving;
  bool get unsaved => _unsaved;
  D? get document => _document;

  /// Reads the document from the server.
  Future<D> fetch();

  /// Takes the [document] just opened, or opened again, inside a `setState`.
  void show(D document);

  /// Whether what is on the screen can be saved; if not, the screen says why.
  bool readyToSave() => true;

  /// Sends the changes made to [document]. Answers it as saved, and what to do once that is shown,
  /// inside a `setState`.
  Future<(D, VoidCallback)> store(D document);

  /// What stands under the status line.
  Widget buildContent(
    BuildContext context,
    D document, {
    required bool canEdit,
  });

  void markUnsaved(bool unsaved) {
    if (mounted && unsaved != _unsaved) {
      setState(() {
        _unsaved = unsaved;
        // Reload is offered for as long as the file is another one.
        if (unsaved && !_isChanged(_problem)) {
          _problem = null;
        }
      });
    }
  }

  static bool _isChanged(Exception? problem) =>
      problem is ApiException && problem.key == 'report_changed';

  void showProblem(Exception problem) => setState(() => _problem = problem);

  /// Shows [document], with no changes in it.
  void take(D document) => setState(() {
    _document = document;
    _summary = document.summary;
    _problem = null;
    _unsaved = false;
    show(document);
  });

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      unawaited(_open());
    }
  }

  Future<void> _open() async {
    _failure = null;
    try {
      final document = await fetch();
      if (mounted) {
        take(document);
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          // With a document on the screen, that stays.
          if (_document == null) {
            _failure = error;
          } else {
            _problem = error;
          }
        });
      }
    }
  }

  /// Answers whether the changes are in the file.
  Future<bool> _save() async {
    if (!readyToSave()) {
      return false;
    }
    setState(() {
      _saving = true;
      _unsaved = false;
      _problem = null;
    });
    try {
      final (saved, then) = await store(_document!);
      if (mounted) {
        setState(() {
          _document = saved;
          _summary = saved.summary;
          then();
        });
      }
      return true;
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _problem = error;
          _unsaved = true;
        });
      }
      return false;
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  /// Saves until nothing is left unsaved, as typing goes on during a save. Answers whether all is
  /// in the file; if not, the screen says why.
  Future<bool> saveAll() async {
    while (mounted && _unsaved) {
      if (!await _save()) {
        return false;
      }
    }
    return mounted;
  }

  Future<void> _download() async {
    if (_unsaved) {
      final choice = await askUnsavedDownload(context);
      if (choice == null || !mounted) {
        return;
      }
      if (choice == UnsavedDownload.save && !await _save()) {
        return;
      }
      if (!mounted) {
        return;
      }
    }
    setState(() => _downloading = true);
    await downloadReport(context, widget.reports, _summary);
    if (mounted) {
      setState(() => _downloading = false);
    }
  }

  Future<void> _reload() async {
    if (!_unsaved ||
        await confirmDelete(
          context,
          titleKey: 'reports.reload_question',
          explanationKey: 'reports.reload_explanation',
          confirmKey: 'reports.reload',
        )) {
      await _open();
    }
  }

  Future<void> _leave() async {
    final navigator = Navigator.of(context);
    if (await confirmDelete(
          context,
          titleKey: 'reports.leave_question',
          explanationKey: 'reports.leave_explanation',
          confirmKey: 'reports.leave',
        ) &&
        mounted) {
      navigator.pop();
    }
  }

  Future<void> _choose(_Entry entry) async {
    switch (entry) {
      case _Entry.download:
        await _download();
      case _Entry.rename:
        final renamed = await renameReport(context, widget.reports, _summary);
        if (renamed != null && mounted) {
          setState(() => _summary = renamed);
        }
      case _Entry.delete:
        await deleteReport(context, widget.reports, _summary);
    }
  }

  @override
  Widget build(BuildContext context) {
    final document = _document;
    final canSave = document != null && document.readOnly == null;
    return PopScope(
      canPop: !_unsaved && !_saving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          unawaited(_leave());
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_summary.title),
          actions: [
            if (canSave)
              TextButton(
                onPressed: _unsaved && !_saving
                    ? () => unawaited(_save())
                    : null,
                child: Text(context.t('reports.save')),
              ),
            if (document != null)
              PopupMenuButton<_Entry>(
                tooltip: context.t('player.more'),
                onSelected: (entry) => unawaited(_choose(entry)),
                itemBuilder: (context) => [
                  for (final (entry, key) in [
                    (_Entry.download, 'reports.download'),
                    // As the list just had it.
                    if (widget.report.canManage) ...const [
                      (_Entry.rename, 'reports.rename'),
                      (_Entry.delete, 'reports.delete'),
                    ],
                  ])
                    PopupMenuItem(
                      value: entry,
                      enabled:
                          entry != _Entry.download ||
                          (!_saving && !_downloading),
                      child: Text(context.t(key)),
                    ),
                ],
              ),
          ],
        ),
        body: switch ((document, _failure)) {
          (final document?, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _status(context, document),
              Expanded(
                child: buildContent(context, document, canEdit: canSave),
              ),
            ],
          ),
          (_, final failure?) => Notice(
            text: context.t(errorTextKey(failure, CatalogScope.of(context))),
            color: Theme.of(context).colorScheme.error,
            action: FilledButton.tonal(
              onPressed: () {
                setState(() => _failure = null);
                unawaited(_open());
              },
              child: Text(context.t('browse.reload')),
            ),
          ),
          _ => const Align(
            alignment: Alignment.topCenter,
            child: LinearProgressIndicator(),
          ),
        },
      ),
    );
  }

  Widget _status(BuildContext context, D document) {
    final theme = Theme.of(context);
    final problem = _problem;
    final changed = _isChanged(problem);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: Spacing.medium,
        vertical: Spacing.small,
      ),
      child: Column(
        spacing: Spacing.small,
        children: [
          Text(
            context.t(switch (document.readOnly) {
              _ when _downloading => 'reports.downloading',
              DocumentReadOnly.signed => 'reports.read_only_signed',
              DocumentReadOnly.protected => 'reports.read_only_protected',
              DocumentReadOnly.strict => 'reports.read_only_strict',
              null when _saving => 'reports.saving',
              null when problem != null => errorTextKey(
                problem,
                CatalogScope.of(context),
              ),
              null when _unsaved => 'reports.unsaved',
              null => 'reports.saved',
            }),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: problem == null || _saving || _downloading
                  ? theme.colorScheme.onSurfaceVariant
                  : theme.colorScheme.error,
            ),
          ),
          if (changed)
            FilledButton.tonal(
              onPressed: () => unawaited(_reload()),
              child: Text(context.t('reports.reload')),
            ),
        ],
      ),
    );
  }
}
