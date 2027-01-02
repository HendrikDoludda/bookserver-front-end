import 'dart:async';

import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/video_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/list_screen.dart';
import 'package:bookserver/ui/manage/confirm_delete.dart';
import 'package:bookserver/ui/media/media_collection_choices.dart';
import 'package:bookserver/ui/media/media_image.dart';
import 'package:bookserver/ui/media/media_item_grid.dart';
import 'package:bookserver/ui/media/media_place.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// A media library's collections, in its server's order, as posters with how many movies or shows
/// each holds; one opens its own screen. The libraries to switch to are beside them.
class MediaCollectionsScreen extends StatefulWidget {
  const MediaCollectionsScreen({
    super.key,
    required this.place,
    required this.library,
  });

  final MediaPlace place;
  final MediaLibrary library;

  @override
  State<MediaCollectionsScreen> createState() => _MediaCollectionsScreenState();
}

class _MediaCollectionsScreenState extends State<MediaCollectionsScreen> {
  /// Loads the collections again, keeping them on screen, once one may have changed.
  final _reloads = ValueNotifier(0);

  @override
  void dispose() {
    _reloads.dispose();
    super.dispose();
  }

  Future<void> _open(MediaCollection collection) async {
    await _openCollection(context, widget.place, collection);
    // Only the book server's change in this app.
    if (mounted && widget.place.record is BookServerEntry) {
      _reloads.value++;
    }
  }

  @override
  Widget build(BuildContext context) {
    final place = widget.place;
    return ListScreen<MediaCollection>(
      title: context.t('media.collections'),
      emptyKey: 'media.collections_empty',
      reloadKey: 'home.reload',
      reloadOn: _reloads,
      load: () => place.mediaServers.ask(
        place.record.id,
        (server) => server.collections(widget.library),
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
            onTap: () => unawaited(_open(collection)),
          );
        },
      ),
    );
  }
}

Future<void> _openCollection(
  BuildContext context,
  MediaPlace place,
  MediaCollection collection,
) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => MediaCollectionScreen(place: place, collection: collection),
  ),
);

/// Links to [collections], those a movie or a show is in, on its page; nothing without any.
/// [onClosed] runs once one opened from here closed.
class CollectionLinks extends StatelessWidget {
  const CollectionLinks({
    super.key,
    required this.place,
    required this.collections,
    required this.onClosed,
  });

  final MediaPlace place;
  final List<MediaCollection> collections;
  final VoidCallback onClosed;

  @override
  Widget build(BuildContext context) => collections.isEmpty
      ? const SizedBox.shrink()
      : Wrap(
          spacing: Spacing.small,
          runSpacing: Spacing.small,
          children: [
            for (final collection in collections)
              ActionChip(
                avatar: const Icon(Icons.collections_bookmark),
                label: Text(collection.title),
                tooltip: context.t('media.collection_open', {
                  'name': collection.title,
                }),
                onPressed: () async {
                  await _openCollection(context, place, collection);
                  onClosed();
                },
              ),
          ],
        );
}

/// A collection's movies and shows in its own order, as a library shows its items: a movie opens
/// its details, a show its page, Play plays either, and a long press marks either watched or
/// unwatched. An admin renames or deletes one made by hand in the app bar's menu.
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

  late var _title = widget.collection.title;

  @override
  void dispose() {
    _reloads.dispose();
    super.dispose();
  }

  Future<void> _ask(Future<void> Function(VideoApi api, String token) call) =>
      widget.place.session.authorized(
        (api, token) => call(VideoApi(api), token),
      );

  Future<void> _rename() async {
    final renamed = await askCollectionName<String>(
      context,
      titleKey: 'media.collection_rename',
      name: _title,
      save: (name) async {
        final id = int.parse(widget.collection.id);
        await _ask((api, token) => api.renameCollection(token, id, name));
        return name;
      },
    );
    if (renamed != null && mounted) {
      setState(() => _title = renamed);
    }
  }

  Future<void> _delete() async {
    final confirmed = await confirmDelete(
      context,
      titleKey: 'media.collection_delete_question',
      explanationKey: 'media.collection_delete_explanation',
      values: {'name': _title},
    );
    if (!confirmed || !mounted) {
      return;
    }
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final catalog = CatalogScope.of(context);
    try {
      final id = int.parse(widget.collection.id);
      await _ask((api, token) => api.deleteCollection(token, id));
      navigator.pop();
    } on Exception catch (error) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(catalog.text(errorTextKey(error, catalog)))),
        );
    }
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
      title: _title,
      emptyKey: 'media.collection_empty',
      reloadKey: 'home.reload',
      reloadOn: _reloads,
      load: () => place.mediaServers.ask(
        place.record.id,
        (server) => server.collectionItems(widget.collection),
      ),
      actions: [
        if (widget.collection.byHand && place.account.isAdmin)
          PopupMenuButton<Future<void> Function()>(
            tooltip: context.t('player.more'),
            itemBuilder: (context) => [
              PopupMenuItem(
                value: _rename,
                child: Text(context.t('media.collection_rename')),
              ),
              PopupMenuItem(
                value: _delete,
                child: Text(context.t('media.collection_delete')),
              ),
            ],
            onSelected: (choice) => unawaited(choice()),
          ),
        place.userMenu(),
      ],
      sidebar: place.sidebar(),
      builder: (context, items) =>
          MediaItemGrid(place: place, items: items, onChanged: _changed),
    );
  }
}
