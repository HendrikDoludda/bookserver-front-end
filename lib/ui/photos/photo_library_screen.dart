import 'dart:async';

import 'package:bookserver/data/photo_items.dart';
import 'package:bookserver/data/photo_source.dart';
import 'package:bookserver/data/photos_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/count_line.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/filter_bar.dart';
import 'package:bookserver/ui/notice.dart';
import 'package:bookserver/ui/photos/loaded_body.dart';
import 'package:bookserver/ui/photos/photo_album_card.dart';
import 'package:bookserver/ui/photos/photo_album_screen.dart';
import 'package:bookserver/ui/photos/photo_place.dart';
import 'package:bookserver/ui/photos/photo_timeline.dart';
import 'package:bookserver/ui/photos/timeline_pages.dart';
import 'package:bookserver/ui/sidebar_scaffold.dart';
import 'package:bookserver/ui/source_place.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// A photo library: its timeline — its photos under month headings, newest first, through the filters
/// chosen while the screen is open — and its albums on two tabs, or its albums alone where
/// [place]'s source keeps no timeline, with the libraries to switch to beside them. A device that can't display HEIC is told how many photos it is shown.
class PhotoLibraryScreen extends StatefulWidget {
  const PhotoLibraryScreen({
    super.key,
    required this.place,
    required this.library,
  });

  final PhotoPlace place;
  final SourceLibrary library;

  @override
  State<PhotoLibraryScreen> createState() => _PhotoLibraryScreenState();
}

class _PhotoLibraryScreenState extends State<PhotoLibraryScreen>
    with SingleTickerProviderStateMixin {
  /// The timeline's tab, then the albums'.
  late final _tabs = TabController(length: 2, vsync: this)
    ..addListener(_tabChanged);

  /// The timeline's photos; null without a timeline.
  late final TimelinePages? _pages = switch (widget.place.source) {
    final PhotoTimelineSource source => TimelinePages(
      loadMonths: () => source.monthsOf(widget.library.key, filters: _filters),
      loadPhotos: (offset, limit) => source.photosOf(
        widget.library.key,
        offset: offset,
        limit: limit,
        filters: _filters,
      ),
    ),
    _ => null,
  };

  /// The cameras and the years of the timeline's photos; null without a timeline.
  late final FilterValues<PhotoFilterValues>? _choices =
      switch (widget.place.source) {
        final PhotoTimelineSource source => FilterValues(
          () => source.filtersOf(widget.library.key),
        ),
        _ => null,
      };
  var _filters = PhotoFilters.none;

  List<SourceAlbum>? _albums;
  Exception? _albumsError;
  var _albumsLoading = false;

  /// The tab on screen.
  var _tab = 0;

  bool get _onAlbums => _pages == null || _tab == 1;

  @override
  void initState() {
    super.initState();
    unawaited(_pages == null ? _loadAlbums() : _loadTimeline());
  }

  Future<void> _loadTimeline() async {
    _choices?.listLoads(_filters);
    await _pages?.load();
  }

  void _filter(PhotoFilters filters) {
    setState(() => _filters = filters);
    _choices?.listLoads(filters);
    unawaited(_pages?.startOver());
  }

  @override
  void dispose() {
    _tabs.dispose();
    _pages?.dispose();
    _choices?.dispose();
    super.dispose();
  }

  void _tabChanged() {
    if (_tabs.index == _tab) {
      return;
    }
    setState(() => _tab = _tabs.index);
    if (_onAlbums && _albums == null && !_albumsLoading) {
      unawaited(_loadAlbums());
    }
  }

  Future<void> _loadAlbums() async {
    setState(() => _albumsLoading = true);
    try {
      final albums = await widget.place.source.albums(widget.library.key);
      if (mounted) {
        setState(() {
          _albums = albums;
          _albumsError = null;
        });
      }
    } on Exception catch (error) {
      if (mounted) {
        setState(() => _albumsError = error);
      }
    } finally {
      if (mounted) {
        setState(() => _albumsLoading = false);
      }
    }
  }

  void _openAlbum(SourceAlbum album) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => PhotoAlbumScreen(place: widget.place, album: album),
    ),
  );

  @override
  Widget build(BuildContext context) => switch (_pages) {
    final pages? => ListenableBuilder(
      listenable: pages,
      builder: (context, _) => _screen(
        context,
        loading: _onAlbums ? _albumsLoading : pages.loading,
        onReload: _onAlbums ? _loadAlbums : _loadTimeline,
        bottom: TabBar(
          controller: _tabs,
          tabs: [
            Tab(text: context.t('photos.timeline')),
            Tab(text: context.t('photos.albums')),
          ],
        ),
        // Both stay built, so the timeline is where it was when its tab comes back.
        body: IndexedStack(
          index: _tab,
          sizing: StackFit.expand,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ListenableBuilder(
                  listenable: Listenable.merge([_choices]),
                  builder: (context, _) => _filterBar(context),
                ),
                Expanded(
                  child: LoadedBody(
                    loading: pages.loading,
                    error: pages.error,
                    onReload: _loadTimeline,
                    child: _timeline(context, pages),
                  ),
                ),
              ],
            ),
            _albumsBody(context),
          ],
        ),
      ),
    ),
    null => _screen(
      context,
      loading: _albumsLoading,
      onReload: _loadAlbums,
      body: _albumsBody(context),
    ),
  };

  Widget _screen(
    BuildContext context, {
    required bool loading,
    required VoidCallback onReload,
    required Widget body,
    PreferredSizeWidget? bottom,
  }) => SidebarScaffold(
    title: widget.library.name,
    actions: [
      IconButton(
        icon: const Icon(Icons.refresh),
        tooltip: context.t('browse.reload'),
        onPressed: loading ? null : onReload,
      ),
      widget.place.userMenu(),
    ],
    bottom: bottom,
    sidebar: widget.place.sidebar,
    body: body,
  );

  Widget _albumsBody(BuildContext context) => LoadedBody(
    loading: _albumsLoading,
    error: _albumsError,
    onReload: _loadAlbums,
    child: _albumGrid(context),
  );

  Widget _filterBar(BuildContext context) {
    final choices = _choices?.values;
    if (choices == null) {
      return const SizedBox.shrink();
    }
    return FilterBar(
      onClear: _filters.any ? () => _filter(PhotoFilters.none) : null,
      children: [
        FilterChoice<int>(
          name: context.t('browse.sort_year'),
          values: choices.years,
          labelOf: (year) => '$year',
          chosen: _filters.year,
          onChosen: (year) =>
              _filter(PhotoFilters(camera: _filters.camera, year: year)),
        ),
        FilterChoice<String>(
          name: context.t('photos.camera'),
          values: choices.cameras,
          labelOf: (camera) => camera,
          chosen: _filters.camera,
          onChosen: (camera) =>
              _filter(PhotoFilters(camera: camera, year: _filters.year)),
        ),
      ],
    );
  }

  Widget? _timeline(BuildContext context, TimelinePages pages) {
    final months = pages.months;
    if (months == null) {
      return null;
    }
    if (months.photoCount == 0) {
      return _filters.any
          ? Notice(
              text: context.t('photos.none_match'),
              action: TextButton(
                onPressed: () => _filter(PhotoFilters.none),
                child: Text(context.t('browse.clear_filters')),
              ),
            )
          : Notice(text: context.t('photos.empty'));
    }
    return withCountLine(
      photoCountText(context, months.photoCount, months.listedCount),
      // Flutter's grid asks a layout of its own for a first child even when there is none.
      months.listedCount == 0
          ? const SizedBox.expand()
          : PhotoTimeline(source: widget.place.source, pages: pages),
    );
  }

  Widget? _albumGrid(BuildContext context) {
    final albums = _albums;
    if (albums == null) {
      return null;
    }
    if (albums.isEmpty) {
      return Notice(text: context.t('photos.empty'));
    }
    return withCountLine(
      context.plural('photos.album_count', albums.length),
      CoverGrid(
        itemCount: albums.length,
        withDetail: true,
        aspectRatio: Covers.albumAspectRatio,
        itemBuilder: (context, index) => PhotoAlbumCard(
          source: widget.place.source,
          album: albums[index],
          onTap: () => _openAlbum(albums[index]),
        ),
      ),
    );
  }
}
