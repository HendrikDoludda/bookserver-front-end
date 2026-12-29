import 'dart:async';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/manage_api.dart';
import 'package:bookserver/data/scan_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/date_text.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/format_name.dart';
import 'package:bookserver/ui/notice.dart';
import 'package:bookserver/ui/size_text.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// The server's scans of its added folders: the one that runs, with the book it reads, the one that
/// waits, and how the last one ended — its problems by folder, then where its time went; Scan all
/// starts one. While a scan runs or waits, the
/// status is asked for again every 2 seconds.
class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key, required this.session});

  final SessionController session;

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

// Often enough that the counts move while one watches, rare enough to cost the server nothing.
const _pollEvery = Duration(seconds: 2);

class _ScanScreenState extends State<ScanScreen> {
  ScanStatus? _status;

  /// The added folders' paths by id, which head the last scan's problems.
  var _folders = const <int, String>{};

  /// When the scan ended that [_folders] were loaded for: they load once for each scan with
  /// problems.
  DateTime? _foldersFor;

  /// Why the last load failed; the status before it stays on screen, no longer asked for.
  String? _errorKey;

  /// Whether a load an admin asked for — the first one, Reload — is on its way.
  var _loading = true;

  var _starting = false;
  Timer? _next;

  /// Counts the loads: an answer to any but the latest is dropped.
  var _loads = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _next?.cancel();
    super.dispose();
  }

  void _reload() {
    setState(() => _loading = true);
    _load();
  }

  Future<void> _load() async {
    _next?.cancel();
    final load = ++_loads;
    try {
      final (status, folders) = await widget.session.authorized((
        api,
        token,
      ) async {
        final status = await ScanApi(api).status(token);
        final last = status.last;
        final folders =
            last != null &&
                last.problems.isNotEmpty &&
                last.finishedAt != _foldersFor
            ? await ManageApi(api).directories(token)
            : null;
        return (status, folders);
      });
      if (mounted && load == _loads) {
        _show(status, folders);
      }
    } on Exception catch (error) {
      if (mounted && load == _loads) {
        setState(
          () => _errorKey = errorTextKey(error, CatalogScope.of(context)),
        );
      }
    } finally {
      if (mounted && load == _loads) {
        setState(() => _loading = false);
      }
    }
  }

  /// Shows [status], the newest answer, heading its problems with [folders] when given, and asks
  /// again in a while if a scan runs or waits.
  void _show(ScanStatus status, [List<ManagedDirectory>? folders]) {
    setState(() {
      _status = status;
      _errorKey = null;
      _loading = false;
      if (folders != null) {
        _folders = {for (final folder in folders) folder.id: folder.path};
        _foldersFor = status.last?.finishedAt;
      }
    });
    _next?.cancel();
    if (status.busy) {
      _next = Timer(_pollEvery, _load);
    }
  }

  Future<void> _scanAll() async {
    // Taken now: the screen may be closed by the time the server answers.
    final messenger = ScaffoldMessenger.of(context);
    final catalog = CatalogScope.of(context);
    setState(() => _starting = true);
    try {
      final status = await widget.session.authorized(
        (api, token) => ScanApi(api).scanAll(token),
      );
      if (mounted) {
        // A load still on its way may answer the status from before.
        _loads++;
        _show(status);
      }
    } on Exception catch (error) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(catalog.text(errorTextKey(error, catalog)))),
        );
      // Another scan started meanwhile, which the status shows.
      if (error is ApiException && error.key == 'scan_in_progress' && mounted) {
        _reload();
      }
    } finally {
      if (mounted) {
        setState(() => _starting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(context.t('manage.scans')),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: context.t('manage.reload'),
            onPressed: _loading ? null : _reload,
          ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          _content(context),
          if (_loading)
            const Align(
              alignment: Alignment.topCenter,
              child: LinearProgressIndicator(),
            ),
        ],
      ),
    );
  }

  Widget _content(BuildContext context) {
    final error = Theme.of(context).colorScheme.error;
    final status = _status;
    if (status == null) {
      return switch (_errorKey) {
        final errorKey? => Notice(
          text: context.t(errorKey),
          color: error,
          action: FilledButton.tonal(
            onPressed: _loading ? null : _reload,
            child: Text(context.t('manage.reload')),
          ),
        ),
        null => const SizedBox.shrink(),
      };
    }
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: Widths.reading),
        child: ListView(
          padding: const EdgeInsets.all(Spacing.medium),
          children: [
            if (_errorKey case final errorKey?)
              Padding(
                padding: const EdgeInsets.only(bottom: Spacing.medium),
                child: Text(
                  context.t(errorKey),
                  style: TextStyle(color: error),
                ),
              ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: FilledButton.icon(
                icon: const Icon(Icons.sync),
                label: Text(context.t('manage.scan_all')),
                onPressed: status.busy || _starting ? null : _scanAll,
              ),
            ),
            if (status.current case final current?) _RunningCard(scan: current),
            if (status.pending case final pending?)
              _WaitingCard(scan: pending, afterRunning: status.current != null),
            if (!status.busy)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: Spacing.medium),
                child: Text(context.t('manage.scan_idle')),
              ),
            if (status.last case final last?)
              _LastCard(scan: last, folders: _folders),
          ],
        ),
      ),
    );
  }
}

class _RunningCard extends StatelessWidget {
  const _RunningCard({required this.scan});

  final RunningScan scan;

  @override
  Widget build(BuildContext context) {
    final walking = scan.phase == ScanPhase.walking;
    return _ScanCard(
      titleKey: 'manage.scan_running',
      children: [
        Text(
          walking
              ? context.t('manage.scan_phase_walking')
              : context.t('manage.scan_phase_reading', {
                  'done': context.number(scan.handled),
                  'found': context.number(scan.found),
                }),
        ),
        LinearProgressIndicator(
          value: walking || scan.found == 0 ? null : scan.handled / scan.found,
        ),
        if (scan.book case final book?)
          Text(context.t('manage.scan_book', {'book': book})),
        Text(
          context.t('manage.scan_started_at', {
            'time': dateTimeText(context, scan.startedAt),
          }),
        ),
        Text(context.t('manage.scan_elapsed', {'time': _clock(scan.elapsed)})),
        _Counts([
          ('manage.scan_found', scan.found),
          ('manage.scan_added', scan.added),
          ('manage.scan_updated', scan.updated),
          ('manage.scan_unchanged', scan.unchanged),
          ('manage.scan_moved', scan.moved),
          ('manage.scan_problems', scan.failed),
        ]),
        _ScopeAndTriggers(folders: scan.folders, triggers: scan.triggers),
      ],
    );
  }
}

class _WaitingCard extends StatelessWidget {
  const _WaitingCard({required this.scan, required this.afterRunning});

  final PendingScan scan;

  /// Whether it waits for a running scan, rather than to be picked up at once.
  final bool afterRunning;

  @override
  Widget build(BuildContext context) {
    return _ScanCard(
      titleKey: 'manage.scan_waiting',
      children: [
        if (afterRunning) Text(context.t('manage.scan_waiting_help')),
        _ScopeAndTriggers(folders: scan.folders, triggers: scan.triggers),
      ],
    );
  }
}

class _LastCard extends StatelessWidget {
  const _LastCard({required this.scan, required this.folders});

  final FinishedScan scan;

  /// The added folders' paths by id; a problem in a folder not among them shows without one.
  final Map<int, String> folders;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final failed = scan.outcome == ScanOutcome.failed;
    final groups = <int, List<ScanProblem>>{};
    for (final problem in scan.problems) {
      (groups[problem.directoryId] ??= []).add(problem);
    }
    return _ScanCard(
      titleKey: 'manage.scan_last',
      children: [
        Text(
          context.t(failed ? 'manage.scan_failed' : 'manage.scan_completed'),
          style: failed ? TextStyle(color: theme.colorScheme.error) : null,
        ),
        Text(
          context.t('manage.scan_finished_at', {
            'time': dateTimeText(context, scan.finishedAt),
          }),
        ),
        Text(
          context.t('manage.scan_took', {
            'time': _clock(scan.finishedAt.difference(scan.startedAt)),
          }),
        ),
        _Counts([
          ('manage.scan_added', scan.added),
          ('manage.scan_updated', scan.updated),
          ('manage.scan_unchanged', scan.unchanged),
          ('manage.scan_moved', scan.moved),
          ('manage.scan_removed', scan.removed),
          ('manage.scan_problems', scan.problemCount),
        ]),
        _ScopeAndTriggers(folders: scan.folders, triggers: scan.triggers),
        if (scan.problems.isNotEmpty) ...[
          Text(
            context.t('manage.scan_problems'),
            style: theme.textTheme.titleSmall,
          ),
          for (final MapEntry(key: directoryId, value: problems)
              in groups.entries) ...[
            if (folders[directoryId] case final path?)
              Text(path, style: theme.textTheme.labelLarge),
            for (final problem in problems) _ProblemLine(problem: problem),
          ],
          if (scan.problemCount > scan.problems.length)
            Text(
              context.t('manage.scan_problems_shown', {
                'shown': context.number(scan.problems.length),
                'total': context.number(scan.problemCount),
              }),
            ),
        ],
        if (scan.measures case final measures?) _Measures(measures: measures),
      ],
    );
  }
}

/// Where a finished scan's time went: each step's time, the bytes it hashed, its slowest books.
class _Measures extends StatelessWidget {
  const _Measures({required this.measures});

  final ScanMeasures measures;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.small,
      children: [
        Text(context.t('manage.scan_steps'), style: text.titleSmall),
        _Figures([
          ('manage.scan_step_walk', _seconds(context, measures.walk)),
          ('manage.scan_step_hash', _seconds(context, measures.hash)),
          ('manage.scan_step_details', _seconds(context, measures.details)),
          ('manage.scan_step_store', _seconds(context, measures.store)),
        ]),
        if (measures.threads > 1)
          Text(
            context.t('manage.scan_threads', {
              'count': context.number(measures.threads),
            }),
          ),
        Text(
          context.t('manage.scan_bytes_hashed', {
            'size': sizeText(context, measures.bytesHashed),
          }),
        ),
        if (measures.slowest.isNotEmpty) ...[
          Text(context.t('manage.scan_slowest'), style: text.titleSmall),
          for (final book in measures.slowest)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: Spacing.medium),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(book.path),
                  Text(
                    [
                      ?formatName(context, book.format),
                      if (book.size case final size?) sizeText(context, size),
                      _seconds(context, book.took),
                    ].join(' · '),
                    style: text.bodySmall,
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }
}

/// [duration] as a clock writes it: 4:05, and 1:02:03 from an hour on.
String _clock(Duration duration) {
  final total = duration.inSeconds;
  final (hours, minutes, seconds) = (
    total ~/ 3600,
    total ~/ 60 % 60,
    total % 60,
  );
  String twoDigits(int number) => number.toString().padLeft(2, '0');
  return hours > 0
      ? '$hours:${twoDigits(minutes)}:${twoDigits(seconds)}'
      : '$minutes:${twoDigits(seconds)}';
}

/// [duration] in seconds, to a tenth.
String _seconds(BuildContext context, Duration duration) => context.t(
  'manage.scan_seconds',
  {'seconds': context.number((duration.inMilliseconds / 100).round() / 10)},
);

/// A problem under its folder: its path inside the folder — none for the folder itself — over
/// what went wrong.
class _ProblemLine extends StatelessWidget {
  const _ProblemLine({required this.problem});

  final ScanProblem problem;

  @override
  Widget build(BuildContext context) {
    final catalog = CatalogScope.of(context);
    final key = 'scan_problems.${problem.key}';
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: Spacing.medium),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (problem.path.isNotEmpty) Text(problem.path),
          Text(
            catalog.text(
              catalog.has(key) ? key : 'connection.unexpected_answer',
            ),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
      ),
    );
  }
}

/// A section of the screen: its title over its lines.
class _ScanCard extends StatelessWidget {
  const _ScanCard({required this.titleKey, required this.children});

  final String titleKey;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(top: Spacing.medium),
      child: Padding(
        padding: const EdgeInsets.all(Spacing.medium),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.small,
          children: [
            Text(
              context.t(titleKey),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            ...children,
          ],
        ),
      ),
    );
  }
}

/// Counts of books, each its label over its number.
class _Counts extends StatelessWidget {
  const _Counts(this.counts);

  /// Each count's label key and number.
  final List<(String, int)> counts;

  @override
  Widget build(BuildContext context) => _Figures([
    for (final (labelKey, count) in counts) (labelKey, context.number(count)),
  ]);
}

/// Figures, each its label over its value.
class _Figures extends StatelessWidget {
  const _Figures(this.figures);

  /// Each figure's label key and value.
  final List<(String, String)> figures;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Wrap(
      spacing: Spacing.large,
      runSpacing: Spacing.small,
      children: [
        for (final (labelKey, value) in figures)
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(context.t(labelKey), style: text.labelMedium),
              Text(value, style: text.titleMedium),
            ],
          ),
      ],
    );
  }
}

/// What a scan reads — every added folder, or its folders — and what asked for it.
class _ScopeAndTriggers extends StatelessWidget {
  const _ScopeAndTriggers({required this.folders, required this.triggers});

  final List<String>? folders;
  final List<ScanTrigger> triggers;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Spacing.small,
      children: [
        _Detail(
          icon: Icons.folder_outlined,
          lines: switch (folders) {
            final folders? => folders,
            null => [context.t('manage.scan_scope_all')],
          },
        ),
        if (triggers.isNotEmpty)
          _Detail(
            icon: Icons.info_outline,
            lines: [
              for (final trigger in triggers)
                context.t(switch (trigger) {
                  ScanTrigger.request => 'manage.scan_trigger_request',
                  ScanTrigger.directoryAdded =>
                    'manage.scan_trigger_directory_added',
                  ScanTrigger.watcher => 'manage.scan_trigger_watcher',
                }),
            ],
          ),
      ],
    );
  }
}

class _Detail extends StatelessWidget {
  const _Detail({required this.icon, required this.lines});

  final IconData icon;
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Spacing.small,
      children: [
        Icon(icon),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [for (final line in lines) Text(line)],
          ),
        ),
      ],
    );
  }
}
