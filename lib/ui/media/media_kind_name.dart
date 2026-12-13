import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:material_ui/material_ui.dart';

/// [kind]'s product name as the catalog writes it.
String mediaKindName(BuildContext context, MediaServerKind kind) =>
    switch (kind) {
      MediaServerKind.plex => context.t('media.kind_plex'),
      MediaServerKind.jellyfin => context.t('media.kind_jellyfin'),
      MediaServerKind.emby => context.t('media.kind_emby'),
    };
