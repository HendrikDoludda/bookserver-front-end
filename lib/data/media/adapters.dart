import 'package:bookserver/data/media/jellyfin.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/media/plex.dart';
import 'package:http/http.dart' as http;

/// The adapter for [record]'s kind of server, sending through [client].
MediaServer connectMediaServer(
  MediaServerRecord record,
  http.Client client,
  MediaClient app,
) => switch (record.kind) {
  MediaServerKind.jellyfin ||
  MediaServerKind.emby => JellyfinServer(record, client, app),
  MediaServerKind.plex => PlexServer(record, client, app),
};
