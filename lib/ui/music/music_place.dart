import 'package:bookserver/data/book_server_music.dart';
import 'package:bookserver/data/music_source.dart';
import 'package:bookserver/ui/source_place.dart';

/// Where the music screens are, and the [source] they read from.
class MusicPlace extends SourcePlace {
  const MusicPlace({
    required super.session,
    required super.catalogs,
    required super.account,
    required super.downloads,
    required super.audiobooks,
    required super.mediaServers,
    required this.source,
    super.library,
    super.libraries,
    super.sidebar,
  });

  MusicPlace.bookServer({
    required super.session,
    required super.catalogs,
    required super.account,
    required super.downloads,
    required super.audiobooks,
    required super.mediaServers,
    super.library,
    super.libraries,
  }) : source = BookServerMusic(session, downloads: downloads),
       super.bookServer();

  final MusicSource source;
}
