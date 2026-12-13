import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/media/media_image.dart';
import 'package:bookserver/ui/media/media_item_grid.dart';
import 'package:bookserver/ui/media/media_place.dart';
import 'package:material_ui/material_ui.dart';

/// A media library's collections, in its server's order, as posters with how many movies or shows
/// each holds; one opens its own screen. The libraries to switch to are beside them.
class MediaCollectionsScreen extends StatelessWidget {
  const MediaCollectionsScreen({
    super.key,
    required this.place,
    required this.library,
  });

  final MediaPlace place;
  final MediaLibrary library;

  @override
  Widget build(BuildContext context) => ListScreen<MediaCollection>(
    title: context.t('media.collections'),
    emptyKey: 'media.collections_empty',
    reloadKey: 'home.reload',
    load: () => place.mediaServers.ask(
      place.record.id,
      (server) => server.collections(library),
    ),
    actions: [place.userMenu()],
    sidebar: place.sidebar(),
    builder: (context, collections) => CoverGrid(
      itemCount: collections.length,
      withDetail: true,
      itemBuilder: (context, index) {
        final collection = collections[index];
        return CoverCard(
          cover: MediaCover(
            mediaServers: place.mediaServers,
            recordId: place.record.id,
            path: collection.image,
            icon: Icons.collections_bookmark,
          ),
          name: collection.title,
          detail: switch (collection.count) {
            final count? => context.plural('media.collection_count', count),
            null => null,
          },
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  MediaCollectionScreen(place: place, collection: collection),
            ),
          ),
        );
      },
    ),
  );
}

/// A collection's movies and shows in its own order, as a library shows its items: a movie opens
/// its details, a show its page, Play plays either, and a long press marks either watched or
/// unwatched.
class MediaCollectionScreen extends StatefulWidget {
  const MediaCollectionScreen({
    super.key,
    required this.place,
    required this.collection,
  });

  final MediaPlace place;
  final MediaCollection collection;

  @override
  State<MediaCollectionScreen> createState() => _MediaCollectionScreenState();
}

class _MediaCollectionScreenState extends State<MediaCollectionScreen> {
  /// Loads the items again, keeping them on screen, once what the user watched may have changed.
  final _reloads = ValueNotifier(0);

  @override
  void dispose() {
    _reloads.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) {
      _reloads.value++;
    }
  }

  @override
  Widget build(BuildContext context) {
    final place = widget.place;
    return ListScreen<MediaItem>(
      title: widget.collection.title,
      emptyKey: 'media.collection_empty',
      reloadKey: 'home.reload',
      reloadOn: _reloads,
      load: () => place.mediaServers.ask(
        place.record.id,
        (server) => server.collectionItems(widget.collection),
      ),
      actions: [place.userMenu()],
      sidebar: place.sidebar(),
      builder: (context, items) =>
          MediaItemGrid(place: place, items: items, onChanged: _changed),
    );
  }
}
