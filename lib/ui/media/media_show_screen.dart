import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/i18n/catalog_controller.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/duration_text.dart';
import 'package:bookserver/ui/library_sidebar.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/media/media_image.dart';
import 'package:bookserver/ui/media/media_item_card.dart';
import 'package:bookserver/ui/media/media_item_screen.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:bookserver/ui/user_menu.dart';
import 'package:material_ui/material_ui.dart';

/// What the show and season screens share: the app's controllers, the server, the library the
/// sidebar marks, and the book server's libraries it lists.
@immutable
class _Place {
  const _Place({
    required this.session,
    required this.catalogs,
    required this.account,
    required this.downloads,
    required this.mediaServers,
    required this.record,
    required this.library,
    required this.libraries,
  });

  final SessionController session;
  final CatalogController catalogs;
  final AccountController account;
  final DownloadsController downloads;
  final MediaServersController mediaServers;
  final MediaServerRecord record;
  final MediaLibrary library;
  final List<Library> libraries;

  UserMenu userMenu() => UserMenu(
    session: session,
    catalogs: catalogs,
    account: account,
    downloads: downloads,
    mediaServers: mediaServers,
  );

  LibrarySidebar sidebar() => LibrarySidebar(
    session: session,
    catalogs: catalogs,
    account: account,
    downloads: downloads,
    mediaServers: mediaServers,
    libraries: libraries,
    currentMedia: (recordId: record.id, libraryId: library.id),
  );
}

/// A show's seasons as posters, each with how many episodes it has and how many of them the user
/// watched, and the libraries to switch to beside them. A season opens its episodes.
class MediaShowScreen extends StatefulWidget {
  const MediaShowScreen({
    super.key,
    required this.session,
    required this.catalogs,
    required this.account,
    required this.downloads,
    required this.mediaServers,
    required this.record,
    required this.library,
    required this.libraries,
    required this.show,
  });

  final SessionController session;
  final CatalogController catalogs;
  final AccountController account;
  final DownloadsController downloads;
  final MediaServersController mediaServers;

  /// The account's record of the server [show] is on.
  final MediaServerRecord record;

  /// The library [show] is in, which the sidebar marks.
  final MediaLibrary library;

  /// The book server's libraries, as the library grid loaded them, for the sidebar.
  final List<Library> libraries;
  final MediaItem show;

  @override
  State<MediaShowScreen> createState() => _MediaShowScreenState();
}

class _MediaShowScreenState extends State<MediaShowScreen> {
  /// Loads the seasons again, keeping them on screen: a season's episodes were open, and what the
  /// user watched there shows.
  final _reloads = ValueNotifier(0);

  @override
  void dispose() {
    _reloads.dispose();
    super.dispose();
  }

  _Place get _place => _Place(
    session: widget.session,
    catalogs: widget.catalogs,
    account: widget.account,
    downloads: widget.downloads,
    mediaServers: widget.mediaServers,
    record: widget.record,
    library: widget.library,
    libraries: widget.libraries,
  );

  Future<void> _openSeason(MediaItem season) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            _SeasonScreen(place: _place, show: widget.show, season: season),
      ),
    );
    if (mounted) {
      _reloads.value++;
    }
  }

  @override
  Widget build(BuildContext context) {
    final place = _place;
    return ListScreen<MediaItem>(
      title: widget.show.title,
      emptyKey: 'media.show_empty',
      reloadKey: 'home.reload',
      reloadOn: _reloads,
      load: () => widget.mediaServers.ask(
        widget.record.id,
        (server) => server.seasons(widget.show),
      ),
      actions: [place.userMenu()],
      sidebar: place.sidebar(),
      builder: (context, seasons) => CoverGrid(
        itemCount: seasons.length,
        withDetail: true,
        itemBuilder: (context, index) {
          final season = seasons[index];
          final episodes = season.episodes;
          return MediaItemCard(
            mediaServers: widget.mediaServers,
            recordId: widget.record.id,
            item: season,
            detail: episodes == null
                ? null
                : context.plural('media.episode_count', episodes),
            onTap: () => _openSeason(season),
          );
        },
      ),
    );
  }
}

/// A season's episodes, one row each: its picture with how far the user watched it, its number and
/// title, and how long it runs. An episode opens its details.
class _SeasonScreen extends StatefulWidget {
  const _SeasonScreen({
    required this.place,
    required this.show,
    required this.season,
  });

  final _Place place;
  final MediaItem show;
  final MediaItem season;

  @override
  State<_SeasonScreen> createState() => _SeasonScreenState();
}

class _SeasonScreenState extends State<_SeasonScreen> {
  /// Loads the episodes again, keeping them on screen: an episode's details were open, and it may
  /// have played there.
  final _reloads = ValueNotifier(0);

  @override
  void dispose() {
    _reloads.dispose();
    super.dispose();
  }

  Future<void> _openEpisode(MediaItem episode) async {
    final place = widget.place;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MediaItemScreen(
          mediaServers: place.mediaServers,
          record: place.record,
          item: episode,
        ),
      ),
    );
    if (mounted) {
      _reloads.value++;
    }
  }

  @override
  Widget build(BuildContext context) {
    final place = widget.place;
    return ListScreen<MediaItem>(
      title: context.t('media.show_season', {
        'show': widget.show.title,
        'season': widget.season.title,
      }),
      emptyKey: 'media.season_empty',
      reloadKey: 'home.reload',
      reloadOn: _reloads,
      load: () => place.mediaServers.ask(
        place.record.id,
        (server) => server.episodes(widget.season),
      ),
      actions: [place.userMenu()],
      sidebar: place.sidebar(),
      builder: (context, episodes) => ListView.builder(
        padding: coverPagePadding(context),
        itemCount: episodes.length,
        itemBuilder: (context, index) => EpisodeRow(
          mediaServers: place.mediaServers,
          recordId: place.record.id,
          episode: episodes[index],
          onTap: () => _openEpisode(episodes[index]),
        ),
      ),
    );
  }
}

/// An episode's title as its row and its screen show it: its number in the season first, where it
/// has one.
String episodeTitle(BuildContext context, MediaItem episode) =>
    switch (episode.number) {
      final number? => context.t('media.episode_title', {
        'number': number,
        'title': episode.title,
      }),
      null => episode.title,
    };

/// An episode in its season's list: its picture with how far the user watched it, its number and
/// title, and how long it runs; tapped as one button.
class EpisodeRow extends StatelessWidget {
  const EpisodeRow({
    super.key,
    required this.mediaServers,
    required this.recordId,
    required this.episode,
    required this.onTap,
  });

  final MediaServersController mediaServers;
  final String recordId;
  final MediaItem episode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final progress = episode.progress;
    final length = episode.length;
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(Radii.card),
          child: Padding(
            padding: const EdgeInsets.all(Spacing.small),
            child: Row(
              spacing: Spacing.medium,
              children: [
                SizedBox(
                  width: Covers.stillWidth,
                  child: Stack(
                    children: [
                      MediaCover(
                        mediaServers: mediaServers,
                        recordId: recordId,
                        path: episode.image,
                        icon: mediaItemIcon(episode.kind),
                        aspectRatio: Covers.videoAspectRatio,
                      ),
                      if (episode.played)
                        Positioned(
                          top: Spacing.small,
                          right: Spacing.small,
                          child: FinishedCheck(
                            label: context.t('media.watched'),
                          ),
                        )
                      else if (progress != null)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: ProgressBar(progress: progress),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        episodeTitle(context, episode),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (length != null)
                        Text(
                          lengthText(context, length),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
