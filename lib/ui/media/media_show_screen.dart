import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/book_names.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/detail_header.dart';
import 'package:bookserver/ui/duration_text.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/full_screen_route.dart';
import 'package:bookserver/ui/media/media_about.dart';
import 'package:bookserver/ui/media/media_cast_reviews.dart';
import 'package:bookserver/ui/media/media_collections_screen.dart';
import 'package:bookserver/ui/media/media_image.dart';
import 'package:bookserver/ui/media/media_item_card.dart';
import 'package:bookserver/ui/media/media_item_screen.dart';
import 'package:bookserver/ui/media/media_menu.dart';

import 'package:bookserver/ui/media/media_place.dart';
import 'package:bookserver/ui/media/media_plan.dart';
import 'package:bookserver/ui/media/media_scores.dart';
import 'package:bookserver/ui/media/media_play.dart';
import 'package:bookserver/ui/media/recommended.dart';
import 'package:bookserver/ui/media/trailer_button.dart';
import 'package:bookserver/ui/notice.dart';
import 'package:bookserver/ui/player/video_player_screen.dart';
import 'package:bookserver/ui/sidebar_scaffold.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// A show's page: its poster beside what the server knows about it, and Play — or Resume — the
/// episode it has next up, else the first regular season's first; under them a season to choose
/// and that season's episodes — opening at next up's season, else at the first regular one — and
/// tabs for its cast and crew and its reviews where the server has them.
class MediaShowScreen extends StatefulWidget {
  const MediaShowScreen({super.key, required this.place, required this.show});

  final MediaPlace place;
  final MediaItem show;

  @override
  State<MediaShowScreen> createState() => _MediaShowScreenState();
}

class _MediaShowScreenState extends State<MediaShowScreen>
    with TickerProviderStateMixin, MediaSectionTabs {
  MediaDetails? _details;
  List<MediaItem>? _seasons;
  String? _seasonId;
  List<MediaItem>? _episodes;

  /// The episode Play starts.
  MediaItem? _start;
  String? _errorKey;
  String? _episodesErrorKey;
  var _loading = true;
  var _opening = false;

  /// Count the loads asked for: an answer to any but the last one is out of date. A whole load
  /// counts as an episodes load too.
  var _loads = 0;
  var _episodeLoads = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<T> _ask<T>(Future<T> Function(MediaServer server) call) =>
      widget.place.mediaServers.ask(widget.place.record.id, call);

  /// Loads the show again once a page opened from here closed: what the user changed there shows.
  void _reloadShown() {
    if (mounted) {
      _reload();
    }
  }

  void _reload() {
    setState(() => _loading = true);
    _load();
  }

  Future<void> _load() async {
    final load = ++_loads;
    final episodeLoad = ++_episodeLoads;
    final show = widget.show;
    try {
      final answers = await Future.wait<Object?>([
        _ask((server) => server.details(show)),
        _ask((server) => server.seasons(show)),
        _ask((server) => server.nextUp(show)),
      ]);
      final seasons = answers[1]! as List<MediaItem>;
      final nextUp = answers[2] as MediaItem?;
      final season = _seasonOf(seasons, nextUp);
      final regular = firstRegularSeason(seasons);
      final episodes = season == null
          ? const <MediaItem>[]
          : await _ask((server) => server.episodes(season));
      final start =
          nextUp ??
          (regular == null || regular.id == season?.id
                  ? episodes
                  : await _ask((server) => server.episodes(regular)))
              .firstOrNull;
      if (mounted && load == _loads) {
        final details = answers[0]! as MediaDetails;
        setState(() {
          _details = details;
          showSections([
            MediaSection.episodes,
            if (details.people.isNotEmpty) MediaSection.cast,
            if (details.reviews.isNotEmpty) MediaSection.reviews,
          ]);
          _seasons = seasons;
          _seasonId = season?.id;
          _start = start;
          _errorKey = null;
          if (episodeLoad == _episodeLoads) {
            _episodes = episodes;
            _episodesErrorKey = null;
          }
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

  /// The season shown before: still there, it stays; else next up's, else the first regular one.
  MediaItem? _seasonOf(List<MediaItem> seasons, MediaItem? nextUp) =>
      seasons.where((season) => season.id == _seasonId).firstOrNull ??
      seasons
          .where((season) => nextUp != null && season.number == nextUp.season)
          .firstOrNull ??
      firstRegularSeason(seasons);

  Future<void> _chooseSeason(MediaItem season) async {
    final load = ++_episodeLoads;
    setState(() {
      _seasonId = season.id;
      _episodes = null;
      _episodesErrorKey = null;
    });
    try {
      final episodes = await _ask((server) => server.episodes(season));
      if (mounted && load == _episodeLoads) {
        setState(() => _episodes = episodes);
      }
    } on Exception catch (error) {
      if (mounted && load == _episodeLoads) {
        setState(
          () =>
              _episodesErrorKey = errorTextKey(error, CatalogScope.of(context)),
        );
      }
    }
  }

  /// Opens a pushed page — one that [fillsWindow], the player — then loads the show again: what
  /// the user watched there shows.
  Future<void> _open(Widget page, {bool fillsWindow = false}) async {
    await Navigator.of(context).push(
      fillsWindow
          ? FullScreenRoute<void>(builder: (_) => page)
          : MaterialPageRoute<void>(builder: (_) => page),
    );
    if (mounted) {
      _reload();
    }
  }

  void _openEpisode(MediaItem episode) =>
      _open(MediaItemScreen(place: widget.place, item: episode));

  /// Plays [episode] from [start] once its details are in; a failure says why.
  Future<void> _play(MediaItem episode, Duration start) async {
    setState(() => _opening = true);
    final MediaDetails details;
    try {
      details = await _ask((server) => server.details(episode));
    } on Exception catch (error) {
      if (mounted) {
        setState(() => _opening = false);
        final catalog = CatalogScope.of(context);
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text(catalog.text(errorTextKey(error, catalog)))),
          );
      }
      return;
    }
    if (!mounted) {
      return;
    }
    setState(() => _opening = false);
    await _open(
      VideoPlayerScreen(
        mediaServers: widget.place.mediaServers,
        record: widget.place.record,
        details: details,
        start: start,
      ),
      fillsWindow: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final place = widget.place;
    final show = _details?.item ?? widget.show;
    return SidebarScaffold(
      title: show.title,
      actions: [
        IconButton(
          icon: const Icon(Icons.refresh),
          tooltip: context.t('home.reload'),
          onPressed: _loading ? null : _reload,
        ),
        PlanButton(place: place, item: show, onChanged: _reload),
        ?mediaAdminButton(context, place, show, onChanged: _reload),
        place.userMenu(),
      ],
      sidebar: place.sidebar(),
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
    final padding = coverPagePadding(context);
    final seasons = _seasons;
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: padding.copyWith(bottom: 0),
          sliver: SliverToBoxAdapter(child: _header(context)),
        ),
        SliverPadding(
          padding: padding.copyWith(top: Spacing.small),
          sliver: switch ((section, seasons)) {
            (MediaSection.episodes, []) => SliverToBoxAdapter(
              child: Notice(text: context.t('media.show_empty')),
            ),
            (MediaSection.episodes, final seasons?) => _episodesPart(
              context,
              seasons,
            ),
            (MediaSection.cast, _) => CastGrid(
              place: widget.place,
              people: _details?.people ?? const [],
              onClosed: _reloadShown,
            ),
            (MediaSection.reviews, _) => ReviewList(
              reviews: _details?.reviews ?? const [],
            ),
            _ => const SliverToBoxAdapter(),
          },
        ),
        SliverToBoxAdapter(
          child: SimilarTitles(
            place: widget.place,
            item: widget.show,
            details: _details,
            padding: padding.copyWith(top: 0),
            onChanged: _reloadShown,
          ),
        ),
      ],
    );
  }

  Widget _header(BuildContext context) {
    final details = _details;
    final show = details?.item ?? widget.show;
    final place = widget.place;
    final years = details?.status == ShowStatus.running
        ? releaseYears(context, show.year, null)
        : releaseYears(context, show.year, details?.endYear);
    final creators = [
      for (final person in details?.people ?? const <MediaPerson>[])
        if (person.kind == PersonKind.creator) person.name,
    ];
    return DetailHeader(
      picture: MediaCover(
        mediaServers: place.mediaServers,
        recordId: place.record.id,
        path: show.image,
        icon: mediaItemIcon(show.kind),
      ),
      title: show.title,
      details: [
        MediaAbout(
          details: details,
          line: [?years, ?details?.contentRating].join(' · '),
          scores: switch (details?.scores) {
            final scores? => MediaScores(
              place: place,
              item: show,
              scores: scores,
              onChanged: _reload,
            ),
            null => null,
          },
          actions: switch ((_errorKey, details)) {
            (final errorKey?, _) => DetailsFailure(
              errorKey: errorKey,
              onReload: _loading ? null : _reload,
            ),
            (null, final details?) => _actions(context, details),
            (null, null) => null,
          },
          credits: [
            if (creators.isNotEmpty)
              context.t('media.created_by', {'names': creators.join(', ')}),
            if (details != null && details.studios.isNotEmpty)
              details.studios.join(', '),
          ],
          collections: CollectionLinks(
            place: place,
            collections: details?.collections ?? const [],
            onClosed: _reloadShown,
          ),
        ),
      ],
      heading: sectionHeading(context),
      tabs: sectionTabs(context),
    );
  }

  /// Play and the show's trailers; null without either.
  Widget? _actions(BuildContext context, MediaDetails details) {
    final actions = [
      ?_playButton(context),
      if (details.trailers.isNotEmpty)
        TrailerButton(place: widget.place, trailers: details.trailers),
    ];
    if (actions.isEmpty) {
      return null;
    }
    return Wrap(
      spacing: Spacing.small,
      runSpacing: Spacing.small,
      children: actions,
    );
  }

  /// Play, or Resume where the server has the user's place in the episode.
  Widget? _playButton(BuildContext context) {
    final episode = _start;
    if (episode == null) {
      return null;
    }
    final position = episode.resumeAt;
    final name = episodeCode(context, episode);
    return FilledButton.icon(
      icon: _opening
          ? const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.play_arrow),
      label: Text(
        position != null
            ? context.t('media.resume_episode', {
                'episode': name,
                'time': durationText(position),
              })
            : context.t('media.play_episode', {'episode': name}),
      ),
      onPressed: _opening
          ? null
          : () => _play(episode, position ?? Duration.zero),
    );
  }

  /// The season to choose, and its episodes under it.
  Widget _episodesPart(BuildContext context, List<MediaItem> seasons) {
    final season = seasons
        .where((season) => season.id == _seasonId)
        .firstOrNull;
    final episodes = _episodes;
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: DropdownMenu<MediaItem>(
              // A new selection from a load shows: the menu takes it only when first built.
              key: ValueKey(season?.id),
              initialSelection: season,
              label: Text(context.t('media.season')),
              onSelected: (chosen) {
                if (chosen != null && chosen.id != _seasonId) {
                  _chooseSeason(chosen);
                }
              },
              dropdownMenuEntries: [
                for (final season in seasons)
                  DropdownMenuEntry(
                    value: season,
                    label: mediaTitle(context, season),
                    trailingIcon: switch (_seasonCount(context, season)) {
                      final count? => Text(count),
                      null => null,
                    },
                  ),
              ],
            ),
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: Spacing.small)),
        switch ((_episodesErrorKey, episodes)) {
          (final errorKey?, _) => SliverToBoxAdapter(
            child: DetailsFailure(
              errorKey: errorKey,
              onReload: season == null ? null : () => _chooseSeason(season),
            ),
          ),
          (null, null) => const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(Spacing.large),
              child: Center(child: CircularProgressIndicator()),
            ),
          ),
          (null, []) => SliverToBoxAdapter(
            child: Notice(text: context.t('media.season_empty')),
          ),
          (null, final episodes?) => SliverList.builder(
            itemCount: episodes.length,
            // The list builds every row in its own context: the menu needs the row's.
            itemBuilder: (context, index) => Builder(
              builder: (rowContext) => EpisodeRow(
                mediaServers: widget.place.mediaServers,
                recordId: widget.place.record.id,
                episode: episodes[index],
                onTap: () => _openEpisode(episodes[index]),
                onLongPress: () => offerMediaMenu(
                  rowContext,
                  this.context,
                  widget.place,
                  episodes[index],
                  onChanged: _reload,
                ),
                play: mediaPlayAction(
                  this.context,
                  widget.place,
                  episodes[index],
                  onClosed: () {
                    if (mounted) {
                      _reload();
                    }
                  },
                ),
              ),
            ),
          ),
        },
      ],
    );
  }

  /// How many of [season]'s episodes the user watched of how many, or how many it has.
  String? _seasonCount(BuildContext context, MediaItem season) => switch ((
    season.watched,
    season.episodes,
  )) {
    (final watched?, final episodes?) => context.t('media.season_watched', {
      'watched': context.number(watched),
      'episodes': context.number(episodes),
    }),
    (null, final episodes?) => context.plural('media.episode_count', episodes),
    _ => null,
  };
}

/// An episode's title as its row and its screen show it: its number in the season first, where it
/// has one.
String episodeTitle(BuildContext context, MediaItem episode) =>
    switch ((episode.number, episode.title)) {
      (_, '') || (null, _) => mediaTitle(context, episode),
      (final number?, final title) => context.t('media.episode_title', {
        'number': number,
        'title': title,
      }),
    };

/// An episode in its season's list: its picture with how far the user watched it, its number and
/// title, and how long it runs; tapped as one button, long-pressed for its menu, with [play] at
/// its end if given.
class EpisodeRow extends StatelessWidget {
  const EpisodeRow({
    super.key,
    required this.mediaServers,
    required this.recordId,
    required this.episode,
    required this.onTap,
    this.onLongPress,
    this.play,
  });

  final MediaServersController mediaServers;
  final String recordId;
  final MediaItem episode;

  /// Its play button, a button of its own beside the row's; null for none.
  final CardAction? play;
  final VoidCallback onTap;

  /// What a long press, or a secondary click, does: its menu.
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final progress = episode.progress;
    final length = episode.length;
    final play = this.play;
    final row = MergeSemantics(
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          onSecondaryTap: onLongPress,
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
    if (play == null) {
      return row;
    }
    // Outside the row's merged semantics, which would swallow the button's own.
    return Row(
      children: [
        Expanded(child: row),
        Padding(
          padding: const EdgeInsetsDirectional.only(end: Spacing.small),
          child: CardActionButton(action: play),
        ),
      ],
    );
  }
}
