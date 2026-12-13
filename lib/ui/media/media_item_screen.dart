import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/duration_text.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/media/media_image.dart';
import 'package:bookserver/ui/media/media_item_card.dart';
import 'package:bookserver/ui/media/media_show_screen.dart';
import 'package:bookserver/ui/player/video_player_screen.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// A movie or an episode: its picture, its title, its year or its place in its show, how long it
/// runs and what it is about — from its list entry at once, from the server once it answers — and
/// Play, or Resume from where the user stopped with Play from the start beside it.
class MediaItemScreen extends StatefulWidget {
  const MediaItemScreen({
    super.key,
    required this.mediaServers,
    required this.record,
    required this.item,
  });

  final MediaServersController mediaServers;

  /// The account's record of the server [item] is on.
  final MediaServerRecord record;
  final MediaItem item;

  @override
  State<MediaItemScreen> createState() => _MediaItemScreenState();
}

class _MediaItemScreenState extends State<MediaItemScreen> {
  MediaDetails? _details;
  String? _errorKey;
  var _loading = true;

  /// Counts the loads asked for: an answer to any but the last one is out of date.
  var _loads = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _reload() {
    setState(() => _loading = true);
    _load();
  }

  Future<void> _load() async {
    final load = ++_loads;
    try {
      final details = await widget.mediaServers.ask(
        widget.record.id,
        (server) => server.details(widget.item),
      );
      if (mounted && load == _loads) {
        setState(() {
          _details = details;
          _errorKey = null;
        });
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

  /// Plays the item from [start], then shows the place the server keeps once the player closes.
  Future<void> _play(MediaDetails details, Duration start) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VideoPlayerScreen(
          mediaServers: widget.mediaServers,
          record: widget.record,
          details: details,
          start: start,
        ),
      ),
    );
    if (mounted) {
      _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = _details?.item ?? widget.item;
    final episode = item.kind == MediaItemKind.episode;
    return Scaffold(
      appBar: AppBar(
        title: Text(episode ? item.showTitle ?? item.title : item.title),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: context.t('home.reload'),
            onPressed: _loading ? null : _reload,
          ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          _content(context, item),
          if (_loading)
            const Align(
              alignment: Alignment.topCenter,
              child: LinearProgressIndicator(),
            ),
        ],
      ),
    );
  }

  Widget _content(BuildContext context, MediaItem item) {
    final theme = Theme.of(context);
    final episode = item.kind == MediaItemKind.episode;
    final length = item.length;
    final details = _details;
    final summary = details?.summary;
    final line = [
      if (episode)
        if ((item.season, item.number) case (final season?, final number?))
          context.t('media.season_episode', {
            'season': season,
            'number': number,
          }),
      // A year is a name, not an amount: no digit grouping.
      if (!episode && item.year != null) '${item.year}',
      if (length != null) lengthText(context, length),
    ].join(' · ');
    final pictureWidth = episode
        ? Covers.detailStillWidth
        : Covers.detailPosterWidth;
    return SingleChildScrollView(
      padding: coverPagePadding(context),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: Widths.reading),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Spacing.medium,
            children: [
              Center(
                child: SizedBox(
                  width: pictureWidth,
                  child: MediaCover(
                    mediaServers: widget.mediaServers,
                    recordId: widget.record.id,
                    path: item.image,
                    icon: mediaItemIcon(item.kind),
                    aspectRatio: episode
                        ? Covers.videoAspectRatio
                        : Covers.aspectRatio,
                    // Sharp on a 3× phone screen, as a card's cover is.
                    decodeWidth: (pictureWidth * 3).ceil(),
                  ),
                ),
              ),
              Text(
                episode ? episodeTitle(context, item) : item.title,
                style: theme.textTheme.headlineSmall,
              ),
              if (line.isNotEmpty)
                Text(
                  line,
                  style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
                ),
              if (details != null)
                _actions(context, details)
              else if (_errorKey case final errorKey?)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: Spacing.small,
                  children: [
                    Text(
                      context.t(errorKey),
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                    FilledButton.tonal(
                      onPressed: _loading ? null : _reload,
                      child: Text(context.t('home.reload')),
                    ),
                  ],
                ),
              if (summary != null && summary.isNotEmpty) Text(summary),
            ],
          ),
        ),
      ),
    );
  }

  /// Play, or Resume where the server has the user's place, with Play from the start beside it.
  Widget _actions(BuildContext context, MediaDetails details) {
    final position = details.item.position;
    final resume =
        position != null && position > Duration.zero && !details.item.played;
    return Wrap(
      spacing: Spacing.small,
      runSpacing: Spacing.small,
      children: [
        if (resume) ...[
          FilledButton.icon(
            icon: const Icon(Icons.play_arrow),
            label: Text(
              context.t('media.resume_from', {'time': durationText(position)}),
            ),
            onPressed: () => _play(details, position),
          ),
          OutlinedButton(
            onPressed: () => _play(details, Duration.zero),
            child: Text(context.t('media.play_from_start')),
          ),
        ] else
          FilledButton.icon(
            icon: const Icon(Icons.play_arrow),
            label: Text(context.t('media.play')),
            onPressed: () => _play(details, Duration.zero),
          ),
      ],
    );
  }
}
