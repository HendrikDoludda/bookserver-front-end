import 'dart:async';
import 'dart:math' as math;

import 'package:bookserver/data/photo_items.dart';
import 'package:bookserver/data/photos_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/count_line.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/photos/album_pages.dart';
import 'package:bookserver/ui/photos/loaded_body.dart';
import 'package:bookserver/ui/photos/photo_album_card.dart';
import 'package:bookserver/ui/photos/photo_place.dart';
import 'package:bookserver/ui/photos/photo_tile.dart';
import 'package:bookserver/ui/photos/photo_viewer.dart';
import 'package:bookserver/ui/photos/timeline_layout.dart';
import 'package:bookserver/ui/sidebar_scaffold.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// An album of a photo library: the albums in it, then the photos directly in it, oldest first,
/// with the libraries to switch to beside them.
class PhotoAlbumScreen extends StatefulWidget {
  const PhotoAlbumScreen({super.key, required this.place, required this.album});

  final PhotoPlace place;
  final SourceAlbum album;

  @override
  State<PhotoAlbumScreen> createState() => _PhotoAlbumScreenState();
}

class _PhotoAlbumScreenState extends State<PhotoAlbumScreen> {
  late final _pages = AlbumPages(
    loadContents: () => widget.place.source.contentsOf(widget.album),
    loadPhotos: (offset, limit) => widget.place.source.photosIn(
      widget.album,
      offset: offset,
      limit: limit,
    ),
  );

  final _controller = ScrollController();

  /// Where the photos' grid starts, a tile's side, and how many lie side by side, as last laid out.
  ({double top, double tile, int columns})? _grid;

  @override
  void initState() {
    super.initState();
    unawaited(_pages.load());
  }

  @override
  void dispose() {
    _controller.dispose();
    _pages.dispose();
    super.dispose();
  }

  void _openAlbum(SourceAlbum album) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => PhotoAlbumScreen(place: widget.place, album: album),
    ),
  );

  /// Opens the photo at [index]; closed again, the photo looked at last is in view.
  Future<void> _openPhoto(int index) async {
    final last = await viewPhoto(
      context,
      source: widget.place.source,
      pages: _pages,
      index: index,
    );
    final grid = _grid;
    if (mounted && _controller.hasClients && grid != null) {
      final row = last ~/ grid.columns;
      bringIntoView(
        _controller,
        grid.top + row * (grid.tile + Photos.gap),
        grid.tile,
      );
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _pages,
    builder: (context, _) => SidebarScaffold(
      title: widget.album.name,
      actions: [
        IconButton(
          icon: const Icon(Icons.refresh),
          tooltip: context.t('browse.reload'),
          onPressed: _pages.loading ? null : _pages.load,
        ),
        widget.place.userMenu(),
      ],
      sidebar: widget.place.sidebar,
      body: LoadedBody(
        loading: _pages.loading,
        error: _pages.error,
        onReload: _pages.load,
        child: switch (_pages.head) {
          final contents? => _contents(context, contents),
          null => null,
        },
      ),
    ),
  );

  Widget _contents(BuildContext context, PhotoAlbumContents contents) {
    final albums = contents.albums;
    return withCountLine(
      [
        if (albums.isNotEmpty)
          context.plural('photos.album_count', albums.length),
        if (contents.photoCount > 0 || albums.isEmpty)
          photoCountText(context, contents.photoCount, contents.listedCount),
      ].join(' · '),
      Builder(
        builder: (context) {
          final padding = MediaQuery.paddingOf(context);
          return CustomScrollView(
            controller: _controller,
            slivers: [
              if (albums.isNotEmpty)
                SliverPadding(
                  padding:
                      EdgeInsets.only(
                        left: padding.left,
                        right: padding.right,
                      ) +
                      const EdgeInsets.all(Spacing.medium),
                  sliver: SliverCoverGrid(
                    itemCount: albums.length,
                    withDetail: true,
                    aspectRatio: Covers.albumAspectRatio,
                    itemBuilder: (context, index) => PhotoAlbumCard(
                      source: widget.place.source,
                      album: albums[index],
                      onTap: () => _openAlbum(albums[index]),
                    ),
                  ),
                )
              else
                const SliverToBoxAdapter(
                  child: SizedBox(height: Spacing.medium),
                ),
              SliverPadding(
                padding: EdgeInsets.only(
                  left: padding.left,
                  right: padding.right,
                  bottom: padding.bottom,
                ),
                sliver: SliverLayoutBuilder(
                  builder: (context, constraints) =>
                      _photos(contents.listedCount, constraints),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _photos(int count, SliverConstraints constraints) {
    final width = constraints.crossAxisExtent;
    final columns = tileColumns(width, Photos.maxTileWidth, Photos.gap);
    final tile = math.max(0.0, (width - Photos.gap * (columns - 1)) / columns);
    _grid = (
      top: constraints.precedingScrollExtent,
      tile: tile,
      columns: columns,
    );
    // The photos on screen, and a screenful before and after them.
    final stride = tile + Photos.gap;
    final screen = constraints.viewportMainAxisExtent;
    final first =
        math.max(0, (constraints.scrollOffset - screen) ~/ stride) * columns;
    final last =
        ((constraints.scrollOffset + 2 * screen) ~/ stride + 1) * columns - 1;
    // After the layout this runs in: a page that comes in rebuilds the screen.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _pages.want(first, last);
      }
    });
    return SliverGrid.builder(
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        mainAxisSpacing: Photos.gap,
        crossAxisSpacing: Photos.gap,
      ),
      itemCount: count,
      itemBuilder: (context, index) => PhotoTile(
        source: widget.place.source,
        photo: _pages.photoAt(index),
        onTap: () => _openPhoto(index),
      ),
    );
  }
}
