import 'dart:async';

import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/watch_room.dart';
import 'package:bookserver/data/watch_room_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/date_text.dart';
import 'package:bookserver/ui/detail_header.dart';
import 'package:bookserver/ui/duration_text.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/full_screen_route.dart';
import 'package:bookserver/ui/media/media_about.dart';
import 'package:bookserver/ui/media/media_cast_reviews.dart';
import 'package:bookserver/ui/media/media_collections_screen.dart';
import 'package:bookserver/ui/media/media_image.dart';
import 'package:bookserver/ui/media/media_item_card.dart';
import 'package:bookserver/ui/media/media_names.dart';
import 'package:bookserver/ui/media/media_menu.dart';
import 'package:bookserver/ui/media/media_place.dart';
import 'package:bookserver/ui/media/media_plan.dart';
import 'package:bookserver/ui/media/media_scores.dart';
import 'package:bookserver/ui/media/media_show_screen.dart';
import 'package:bookserver/ui/media/recommended.dart';
import 'package:bookserver/ui/media/trailer_button.dart';
import 'package:bookserver/ui/modules_scope.dart';
import 'package:bookserver/ui/player/video_player_screen.dart';
import 'package:bookserver/ui/sidebar_scaffold.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// A movie's or an episode's page: its poster or still beside its title, its year or its place in
/// its show, how long it runs and what the server knows about it — from its list entry at once,
/// the rest once the server answers — with Play, or Resume from where the user stopped and Play
/// from the start beside it, its trailers and Watch together, then tabs for its cast and crew — an episode's
/// guest stars among them — and its reviews where the server has them. It has the sidebar when
/// opened from a library.
class MediaItemScreen extends StatefulWidget {
  const MediaItemScreen({super.key, required this.place, required this.item});

  final MediaPlace place;
  final MediaItem item;

  @override
  State<MediaItemScreen> createState() => _MediaItemScreenState();
}

class _MediaItemScreenState extends State<MediaItemScreen>
    with TickerProviderStateMixin, MediaSectionTabs {
  /// The item shown: the one opened, then the last one the player played.
  late MediaItem _item = widget.item;
  MediaDetails? _details;
  String? _errorKey;
  var _loading = true;

  /// Whether a watch room is being started.
  var _starting = false;

  /// Counts the loads asked for: an answer to any but the last one is out of date.
  var _loads = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Loads the item again once a page opened from here closed: what the user changed there shows.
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
    try {
      final details = await widget.place.mediaServers.ask(
        widget.place.record.id,
        (server) => server.details(_item),
      );
      if (mounted && load == _loads) {
        setState(() {
          _details = details;
          _errorKey = null;
          showSections([
            if (details.people.isNotEmpty) MediaSection.cast,
            if (details.reviews.isNotEmpty) MediaSection.reviews,
          ]);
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

  /// Plays the item from [start] — in [room], its code shown first if [showRoomCode] — then shows
  /// the place the server keeps once the player closes: of the last episode played, if Next
  /// episode went on.
  Future<void> _play(
    MediaDetails details,
    Duration start, {
    RoomConnection? room,
    bool showRoomCode = false,
  }) async {
    final last = await Navigator.of(context).push(
      FullScreenRoute<MediaItem>(
        builder: (_) => VideoPlayerScreen(
          mediaServers: widget.place.mediaServers,
          record: widget.place.record,
          details: details,
          start: start,
          room: room,
          showRoomCode: showRoomCode,
        ),
      ),
    );
    if (!mounted) {
      return;
    }
    if (last != null && last.id != _item.id) {
      setState(() {
        _item = last;
        _details = null;
        showSections(const []);
      });
    }
    _reload();
  }

  /// Starts a watch room on the item, paused where Resume would play it, and opens the player in
  /// it with its code to hand on.
  Future<void> _watchTogether(MediaDetails details) async {
    final place = widget.place;
    final messenger = ScaffoldMessenger.of(context);
    final catalog = CatalogScope.of(context);
    setState(() => _starting = true);
    final WatchRoom room;
    try {
      room = await place.session.authorized(
        (api, token) => WatchRoomApi(api).start(
          token,
          serverId: place.record.serverId,
          serverName: place.record.name,
          item: RoomItem.of(details.item),
          position: details.item.resumeAt ?? Duration.zero,
        ),
      );
    } on Exception catch (error) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(catalog.text(errorTextKey(error, catalog)))),
        );
      return;
    } finally {
      if (mounted) {
        setState(() => _starting = false);
      }
    }
    final connection = RoomConnection(
      authorized: place.session.authorized,
      room: room,
    );
    if (!mounted) {
      unawaited(connection.leave().whenComplete(connection.dispose));
      return;
    }
    connection.open();
    await _play(
      details,
      room.state.position,
      room: connection,
      showRoomCode: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = _details?.item ?? _item;
    final episode = item.kind == MediaItemKind.episode;
    final place = widget.place;
    final padding = coverPagePadding(context);
    return SidebarScaffold(
      title: episode ? item.showTitle ?? item.title : item.title,
      actions: [
        IconButton(
          icon: const Icon(Icons.refresh),
          tooltip: context.t('home.reload'),
          onPressed: _loading ? null : _reload,
        ),
        PlanButton(place: place, item: item, onChanged: _reload),
        ?mediaAdminButton(context, place, item, onChanged: _reload),
        place.userMenu(),
      ],
      sidebar: place.sidebar(),
      body: Stack(
        fit: StackFit.expand,
        children: [
          CustomScrollView(
            slivers: [
              SliverPadding(
                padding: padding.copyWith(bottom: 0),
                sliver: SliverToBoxAdapter(child: _header(context, item)),
              ),
              SliverPadding(
                padding: padding.copyWith(top: Spacing.small),
                sliver: switch (section) {
                  MediaSection.cast => CastGrid(
                    place: place,
                    people: _details?.people ?? const [],
                    onClosed: _reloadShown,
                  ),
                  MediaSection.reviews => ReviewList(
                    reviews: _details?.reviews ?? const [],
                  ),
                  MediaSection.episodes || null => const SliverToBoxAdapter(),
                },
              ),
              SliverToBoxAdapter(
                child: SimilarTitles(
                  place: place,
                  item: item,
                  details: _details,
                  padding: padding.copyWith(top: 0),
                  onChanged: _reloadShown,
                ),
              ),
            ],
          ),
          if (_loading)
            const Align(
              alignment: Alignment.topCenter,
              child: LinearProgressIndicator(),
            ),
        ],
      ),
    );
  }

  Widget _header(BuildContext context, MediaItem item) {
    final episode = item.kind == MediaItemKind.episode;
    final details = _details;
    final length = item.length;
    final premiered = details?.premiered;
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
      if (episode && premiered != null) dayText(context, premiered),
      ?details?.contentRating,
    ].join(' · ');
    List<String> names(PersonKind kind) => [
      for (final person in details?.people ?? const <MediaPerson>[])
        if (person.kind == kind) person.name,
    ];
    final directors = names(PersonKind.director);
    final writers = names(PersonKind.writer);
    return DetailHeader(
      picture: MediaCover(
        mediaServers: widget.place.mediaServers,
        recordId: widget.place.record.id,
        path: item.image,
        icon: mediaItemIcon(item.kind),
        aspectRatio: episode ? Covers.videoAspectRatio : Covers.aspectRatio,
        decodeWidth: episode ? (Covers.headerStillWidth * 3).ceil() : null,
      ),
      pictureWidth: episode ? Covers.headerStillWidth : Covers.maxTileWidth,
      title: episode ? episodeTitle(context, item) : item.title,
      details: [
        MediaAbout(
          details: details,
          line: line,
          scores: switch (details?.scores) {
            final scores? => MediaScores(
              place: widget.place,
              item: item,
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
            if (directors.isNotEmpty)
              context.t('media.directed_by', {'names': directors.join(', ')}),
            if (writers.isNotEmpty)
              context.t('media.written_by', {'names': writers.join(', ')}),
          ],
          collections: CollectionLinks(
            place: widget.place,
            collections: details?.collections ?? const [],
            onClosed: _reloadShown,
          ),
          file: switch (details?.file) {
            final file? => fileText(file),
            null => null,
          },
        ),
      ],
      heading: sectionHeading(context),
      tabs: sectionTabs(context),
    );
  }

  /// Play, or Resume where the server has the user's place with Play from the start beside it; a
  /// movie's trailers; and Watch together, while the book server's video module is on.
  Widget _actions(BuildContext context, MediaDetails details) {
    final position = details.item.resumeAt;
    return Wrap(
      spacing: Spacing.small,
      runSpacing: Spacing.small,
      children: [
        if (position != null) ...[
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
        if (details.trailers.isNotEmpty)
          TrailerButton(place: widget.place, trailers: details.trailers),
        if (ModulesScope.of(context).isOn('video'))
          OutlinedButton.icon(
            icon: const Icon(Icons.groups),
            label: Text(context.t('media.watch_together')),
            onPressed: _starting ? null : () => _watchTogether(details),
          ),
      ],
    );
  }
}
