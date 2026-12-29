import 'package:bookserver/data/music_items.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:material_ui/material_ui.dart';

/// Who [album] is by: its main artist, else Various artists, else Unknown artist.
String albumArtistName(BuildContext context, Album album) => switch (album) {
  Album(artist: final artist?) => artist.name,
  Album(variousArtists: true) => context.t('music.various_artists'),
  _ => context.t('music.unknown_artist'),
};

/// Who [track] is by: its artists in their order, else Unknown artist.
String trackArtistNames(BuildContext context, Track track) =>
    track.artists.isEmpty
    ? context.t('music.unknown_artist')
    : track.artists.map((artist) => artist.name).join(', ');
