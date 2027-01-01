import 'dart:async';

import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/media/continue_watching.dart';
import 'package:bookserver/ui/media/media_image.dart';
import 'package:bookserver/ui/media/media_place.dart';
import 'package:bookserver/ui/media/media_sign_in.dart';
import 'package:bookserver/ui/media/watch_together.dart';
import 'package:bookserver/ui/modules_scope.dart';
import 'package:bookserver/ui/preferences_scope.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// A server's name over its libraries, with the button that hides them under it or shows them
/// again; [server] is what `Preferences.foldedServers` holds for it.
class ServerHeading extends StatelessWidget {
  const ServerHeading({super.key, required this.server, required this.name});

  final String server;
  final String name;

  @override
  Widget build(BuildContext context) {
    final preferences = PreferencesScope.of(context);
    final folded = preferences.preferences.foldedServers.contains(server);
    return Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              name,
              style: Theme.of(context).textTheme.titleMedium,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        IconButton(
          icon: Icon(folded ? Icons.expand_more : Icons.expand_less),
          tooltip: context.t(folded ? 'home.unfold' : 'home.fold', {
            'name': name,
          }),
          onPressed: () =>
              unawaited(preferences.setFolded(server, folded: !folded)),
        ),
      ],
    );
  }
}

/// The icon of a library of [kind] where it has no picture of its own.
IconData mediaLibraryIcon(MediaLibraryKind kind) => switch (kind) {
  MediaLibraryKind.movies => Icons.movie,
  MediaLibraryKind.shows => Icons.tv,
};

/// Home's sections of the media servers, one sliver under the book server's part: Join watch
/// together while the account has a media server, or the book server videos of its own, and its
/// video module is on; then for each media server its name with a fold button, its Continue
/// watching, then its libraries' cards — or why they aren't there, with what brings them back.
class MediaSections extends StatelessWidget {
  const MediaSections({
    super.key,
    required this.session,
    required this.mediaServers,
    required this.onOpen,
    required this.placeOf,
    this.ownVideo = false,
  });

  final SessionController session;
  final MediaServersController mediaServers;

  /// Whether the book server has movies or shows of its own, which a room can play too.
  final bool ownVideo;

  /// Opens a library's screen.
  final void Function(MediaServerRecord record, MediaLibrary library) onOpen;

  /// What the pages a section opens share, for a server's record.
  final MediaPlace Function(MediaServerRecord record) placeOf;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: mediaServers,
    builder: (context, _) => SliverMainAxisGroup(
      slivers: [
        if ((ownVideo || mediaServers.servers.isNotEmpty) &&
            ModulesScope.of(context).isOn('video'))
          SliverPadding(
            padding: coverPagePadding(context)
                .copyWith(top: Spacing.large, bottom: 0),
            sliver: SliverToBoxAdapter(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.groups),
                  label: Text(context.t('media.watch_together_join')),
                  onPressed: () => joinWatchRoom(
                    context,
                    session: session,
                    mediaServers: mediaServers,
                  ),
                ),
              ),
            ),
          ),
        for (final record in mediaServers.servers)
          _MediaSection(
            key: ValueKey(record.id),
            record: record,
            session: session,
            mediaServers: mediaServers,
            onOpen: onOpen,
            placeOf: placeOf,
          ),
      ],
    ),
  );
}

class _MediaSection extends StatelessWidget {
  const _MediaSection({
    super.key,
    required this.record,
    required this.session,
    required this.mediaServers,
    required this.onOpen,
    required this.placeOf,
  });

  final MediaServerRecord record;
  final SessionController session;
  final MediaServersController mediaServers;
  final void Function(MediaServerRecord record, MediaLibrary library) onOpen;
  final MediaPlace Function(MediaServerRecord record) placeOf;

  @override
  Widget build(BuildContext context) {
    final padding = coverPagePadding(context);
    final folded = PreferencesScope.of(context).preferences.foldedServers
        .contains(record.id);
    final state = mediaServers.librariesOf(record.id);
    final libraries = state.libraries;
    final status = folded ? null : _status(context, state);
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(
        padding.left,
        Spacing.large,
        padding.right,
        0,
      ),
      sliver: SliverMainAxisGroup(
        slivers: [
          SliverToBoxAdapter(
            child: ServerHeading(server: record.id, name: record.name),
          ),
          if (!folded && record.signedIn && state.error == null)
            SliverToBoxAdapter(
              child: ContinueWatching(place: placeOf(record), libraries: state),
            ),
          if (status != null)
            SliverPadding(
              padding: const EdgeInsets.only(top: Spacing.small),
              sliver: SliverToBoxAdapter(child: status),
            ),
          if (!folded &&
              record.signedIn &&
              state.error == null &&
              libraries != null &&
              libraries.isNotEmpty)
            SliverPadding(
              padding: const EdgeInsets.only(top: Spacing.small),
              sliver: SliverCoverGrid(
                itemCount: libraries.length,
                itemBuilder: (context, index) =>
                    _card(context, libraries[index]),
              ),
            ),
        ],
      ),
    );
  }

  /// What shows between the heading and the cards: why there are none and what brings them, or a
  /// bar while they load.
  Widget? _status(BuildContext context, MediaLibraries state) {
    final error = Theme.of(context).colorScheme.error;
    if (!record.signedIn) {
      return _StatusLine(
        text: context.t('media.signed_out'),
        color: error,
        action: FilledButton.tonal(
          onPressed: () => openMediaSignIn(
            context,
            session: session,
            mediaServers: mediaServers,
            kind: record.kind,
            again: record,
          ),
          child: Text(context.t('media.sign_in_again')),
        ),
      );
    }
    if (state.error case final failure?) {
      return _StatusLine(
        text: context.t(errorTextKey(failure, CatalogScope.of(context))),
        color: error,
        action: FilledButton.tonal(
          onPressed: () => unawaited(mediaServers.loadLibraries(id: record.id)),
          child: Text(context.t('home.reload')),
        ),
      );
    }
    final libraries = state.libraries;
    final loading = state.loading || libraries == null;
    return switch (libraries) {
      [] => _StatusLine(text: context.t('home.media_empty'), loading: loading),
      _ when loading => const LinearProgressIndicator(),
      _ => null,
    };
  }

  Widget _card(BuildContext context, MediaLibrary library) => CoverCard(
    cover: MediaCover(
      mediaServers: mediaServers,
      recordId: record.id,
      path: library.image,
      icon: mediaLibraryIcon(library.kind),
    ),
    name: library.name,
    onTap: () => onOpen(record, library),
  );
}

/// A line under a media server's name: [text], and [action] under it, or a bar while [loading].
class _StatusLine extends StatelessWidget {
  const _StatusLine({
    required this.text,
    this.color,
    this.action,
    this.loading = false,
  });

  final String text;
  final Color? color;
  final Widget? action;
  final bool loading;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: Spacing.small,
    children: [
      if (loading) const LinearProgressIndicator(),
      Text(text, style: TextStyle(color: color)),
      ?action,
    ],
  );
}
