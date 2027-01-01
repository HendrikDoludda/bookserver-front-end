import 'dart:async';

import 'package:bookserver/data/online_pass.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:material_ui/material_ui.dart';

/// The catalog keys a module's pass is described with.
enum OnlinePassTexts {
  albums(
    fetch: 'music.fetch_details',
    fetchHelp: 'music.fetch_details_help',
    started: 'music.fetch_details_started',
    idle: 'music.pass_idle',
    progress: 'music.pass_progress',
    all: 'albums',
    counts: 'music.pass_counts',
    completed: 'music.pass_completed',
    unavailable: 'music.pass_provider_unavailable',
    failed: 'music.pass_failed',
  ),
  videos(
    fetch: 'media.fetch_details',
    fetchHelp: 'media.fetch_details_help',
    started: 'media.fetch_details_started',
    idle: 'media.pass_idle',
    progress: 'media.pass_progress',
    all: 'titles',
    counts: 'media.pass_counts',
    completed: 'media.pass_completed',
    unavailable: 'media.pass_provider_unavailable',
    failed: 'media.pass_failed',
  );

  const OnlinePassTexts({
    required this.fetch,
    required this.fetchHelp,
    required this.started,
    required this.idle,
    required this.progress,
    required this.all,
    required this.counts,
    required this.completed,
    required this.unavailable,
    required this.failed,
  });

  /// The choice that starts a pass, and the lines under it.
  final String fetch;
  final String fetchHelp;
  final String started;
  final String idle;
  final String progress;

  /// What [progress] calls the number of all the pass looks up.
  final String all;
  final String counts;
  final String completed;
  final String unavailable;
  final String failed;
}

/// An online source whose module looks up all it can in one pass: [source], given the lines that
/// say how the pass goes — asked again every few seconds while one runs —, then the choice that
/// starts one, unless it [canRun] not.
class OnlinePassTiles extends StatefulWidget {
  const OnlinePassTiles({
    super.key,
    required this.texts,
    required this.load,
    required this.start,
    required this.source,
    this.canRun = true,
  });

  final OnlinePassTexts texts;
  final Future<OnlinePassStatus> Function() load;
  final Future<OnlinePassStatus> Function() start;
  final Widget Function(BuildContext context, List<String> statusLines) source;
  final bool canRun;

  @override
  State<OnlinePassTiles> createState() => _OnlinePassTilesState();
}

class _OnlinePassTilesState extends State<OnlinePassTiles> {
  // MusicBrainz's pass looks up about one album a second; TMDB's several titles.
  static const _refreshEvery = Duration(seconds: 3);

  OnlinePassStatus? _status;
  String? _errorKey;
  var _starting = false;
  Timer? _refresh;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      _show(await widget.load());
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => _errorKey = errorTextKey(error, CatalogScope.of(context)),
        );
      }
    }
  }

  void _show(OnlinePassStatus status) {
    if (!mounted) {
      return;
    }
    setState(() {
      _status = status;
      _errorKey = null;
    });
    _refresh?.cancel();
    if (status.running != null) {
      _refresh = Timer(_refreshEvery, _load);
    }
  }

  Future<void> _start() async {
    final messenger = ScaffoldMessenger.of(context);
    final catalog = CatalogScope.of(context);
    setState(() => _starting = true);
    try {
      _show(await widget.start());
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(catalog.text(widget.texts.started))),
        );
    } on Exception catch (error) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(catalog.text(errorTextKey(error, catalog)))),
        );
    } finally {
      if (mounted) {
        setState(() => _starting = false);
      }
    }
  }

  String _counts(BuildContext context, OnlinePassProgress progress) =>
      context.t(widget.texts.counts, {
        'matched': context.number(progress.matched),
        'unmatched': context.number(progress.unmatched),
        'failed': context.number(progress.failed),
      });

  /// How the pass goes: the running one's progress, else how the last ended.
  List<String> _statusLines(BuildContext context) {
    final texts = widget.texts;
    if (_errorKey case final errorKey?) {
      return [context.t(errorKey)];
    }
    final status = _status;
    if (status == null) {
      return const [];
    }
    if (status.running case final running?) {
      return [
        context.t(texts.progress, {
          'done': context.number(running.done),
          texts.all: context.number(running.all),
        }),
        _counts(context, running),
      ];
    }
    if (status.last case final last?) {
      return [
        if (switch (status.outcome) {
              OnlinePassOutcome.completed => texts.completed,
              OnlinePassOutcome.providerUnavailable => texts.unavailable,
              OnlinePassOutcome.failed => texts.failed,
              null => null,
            }
            case final key?)
          context.t(key),
        _counts(context, last),
      ];
    }
    return [if (widget.canRun) context.t(texts.idle)];
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final canStart =
        widget.canRun && status != null && status.running == null && !_starting;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        widget.source(context, _statusLines(context)),
        ListTile(
          leading: const Icon(Icons.travel_explore),
          title: Text(context.t(widget.texts.fetch)),
          subtitle: Text(context.t(widget.texts.fetchHelp)),
          enabled: canStart,
          onTap: canStart ? _start : null,
        ),
      ],
    );
  }
}
