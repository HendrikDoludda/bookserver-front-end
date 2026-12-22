import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Where a book's, an album's or a playlist's download stands, as a mark for its cover:
/// downloaded, waiting, running with how much has arrived, or failed; nothing for one not
/// downloaded. A series' mark stands for its books: the one running or waiting, else downloaded
/// while one is, else a failure.
class DownloadBadge extends StatelessWidget {
  /// The mark of the book [bookId].
  const DownloadBadge.book({
    super.key,
    required this.downloads,
    required int this._bookId,
  }) : _seriesId = null,
       _music = null;

  /// The mark of the series [seriesId].
  const DownloadBadge.series({
    super.key,
    required this.downloads,
    required int this._seriesId,
  }) : _bookId = null,
       _music = null;

  /// The mark of the album or playlist [music].
  const DownloadBadge.music({
    super.key,
    required this.downloads,
    required MusicListKey this._music,
  }) : _bookId = null,
       _seriesId = null;

  final DownloadsController downloads;
  final int? _bookId;
  final int? _seriesId;
  final MusicListKey? _music;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: downloads,
    builder: (context, _) => switch (_state()) {
      null => const SizedBox.shrink(),
      final state => _Mark(state: state),
    },
  );

  _State? _state() {
    if (_music case final music?) {
      if (downloads.storedMusic(music) != null) {
        return const _State.downloaded();
      }
      return switch (downloads.musicJobOf(music)) {
        null => null,
        final job => _State.of(job),
      };
    }
    if (_bookId case final bookId?) {
      if (downloads.stored(bookId) != null) {
        return const _State.downloaded();
      }
      return switch (downloads.jobOf(bookId)) {
        null => null,
        final job => _State.of(job),
      };
    }
    final seriesId = _seriesId!;
    final jobs = [
      for (final job in downloads.jobs)
        if (job.seriesId == seriesId) job,
    ];
    final running = jobs
        .where((job) => job.phase == DownloadPhase.running)
        .firstOrNull;
    if (running != null) {
      return _State.of(running);
    }
    if (jobs.any((job) => job.phase == DownloadPhase.waiting)) {
      return const _State(DownloadPhase.waiting);
    }
    if (downloads.booksOf(seriesId).isNotEmpty) {
      return const _State.downloaded();
    }
    return jobs.isEmpty ? null : const _State(DownloadPhase.failed);
  }
}

/// A download's phase, or null once it is stored, and how much of it has arrived.
class _State {
  const _State(this.phase) : percent = null;

  const _State.downloaded() : phase = null, percent = null;

  _State.of(DownloadTask job) : phase = job.phase, percent = job.percent;

  final DownloadPhase? phase;
  final int? percent;
}

class _Mark extends StatelessWidget {
  const _Mark({required this.state});

  final _State state;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final failed = state.phase == DownloadPhase.failed;
    final foreground = failed ? colors.onError : colors.onHighlight;
    final percent = state.percent;
    return Semantics(
      label: switch (state.phase) {
        null => context.t('browse.downloaded'),
        DownloadPhase.waiting => context.t('browse.download_waiting'),
        DownloadPhase.running => context.t('browse.downloading', {
          'percent': context.number(percent ?? 0),
        }),
        DownloadPhase.failed => context.t('browse.download_failed'),
      },
      child: Container(
        width: Covers.checkCircle,
        height: Covers.checkCircle,
        decoration: BoxDecoration(
          color: failed ? colors.error : colors.highlight,
          shape: BoxShape.circle,
        ),
        alignment: Alignment.center,
        child: switch (state.phase) {
          null => _icon(Icons.download_done, foreground),
          DownloadPhase.waiting => _icon(Icons.schedule, foreground),
          DownloadPhase.failed => _icon(Icons.priority_high, foreground),
          DownloadPhase.running => SizedBox.square(
            dimension: Covers.checkIcon,
            child: CircularProgressIndicator(
              value: percent == null ? null : percent / 100,
              strokeWidth: Covers.badgeRing,
              color: foreground,
            ),
          ),
        },
      ),
    );
  }

  Widget _icon(IconData icon, Color color) =>
      Icon(icon, size: Covers.checkIcon, color: color);
}
