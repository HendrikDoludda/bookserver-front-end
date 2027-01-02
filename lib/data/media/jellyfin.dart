import 'dart:math' as math;

import 'package:bookserver/data/media/capabilities.dart';
import 'package:bookserver/data/media/media_http.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Jellyfin and Emby speak one API — Jellyfin began as a fork of Emby — and differ in what each
/// dialect holds: the headers that sign in, the routes for one user, the oldest version.
enum JellyfinDialect {
  jellyfin(MediaServerKind.jellyfin, prefix: '', oldest: [10, 10]),
  emby(MediaServerKind.emby, prefix: '/emby', oldest: [4, 8]);

  const JellyfinDialect(
    this.kind, {
    required this.prefix,
    required this.oldest,
  });

  final MediaServerKind kind;

  /// What every path starts with.
  final String prefix;

  /// The oldest version the app plays from.
  final List<int> oldest;

  static JellyfinDialect of(MediaServerKind kind) =>
      values.firstWhere((dialect) => dialect.kind == kind);

  /// The headers that name the app and, once signed in, carry the sign-in.
  Map<String, String> headers(
    MediaClient client, {
    required String deviceId,
    String? userId,
    String? token,
  }) {
    final fields = [
      if (this == emby && userId != null) ('UserId', userId),
      ('Client', MediaClient.name),
      ('Device', client.deviceName),
      ('DeviceId', deviceId),
      ('Version', MediaClient.version),
      if (this == jellyfin && token != null) ('Token', token),
    ];
    // Each value is quoted, so one that holds a quote or a comma — a device's name can — is
    // percent-encoded, as both servers' own apps send it.
    final value = fields
        .map((field) => '${field.$1}="${Uri.encodeComponent(field.$2)}"')
        .join(', ');
    return switch (this) {
      jellyfin => {'authorization': 'MediaBrowser $value'},
      emby => {'x-emby-authorization': 'Emby $value', 'x-emby-token': ?token},
    };
  }

  /// The query naming the user, where a route takes the user from it.
  Map<String, String> user(String userId) => switch (this) {
    jellyfin => {'userId': userId},
    emby => {'UserId': userId},
  };
}

// Both servers answer in PascalCase to exactly this; Jellyfin 12 answers anything else, such as
// `*/*`, in camelCase.
const _json = {'accept': 'application/json'};

/// Signs in to Jellyfin or Emby servers.
class JellyfinSignIn {
  JellyfinSignIn(this._client, this._app);

  final http.Client _client;
  final MediaClient _app;

  /// Signs in as [username] with [password] at [address], a Jellyfin or an Emby server, and
  /// answers its record: a new one, or [again]'s signed in again, which the server at [address]
  /// has to be. Throws [NotThatMediaServer] for anything else at [address], [MediaServerTooOld],
  /// [MediaServerCredentialsRefused], `ConnectionException` and `FormatException`.
  Future<MediaServerRecord> signIn({
    required Uri address,
    required String username,
    required String password,
    MediaServerRecord? again,
  }) async {
    final media = MediaHttp(_client, address);
    final info = await media.send('GET', '/System/Info/Public', headers: _json);
    final (dialect, serverId, name, version) = _server(info);
    if (!_atLeast(version, dialect.oldest)) {
      throw MediaServerTooOld(version);
    }
    // The password goes nowhere but to the server the record was made for.
    if (again != null &&
        (again.kind != dialect.kind || again.serverId != serverId)) {
      throw const NotThatMediaServer();
    }
    final deviceId = again?.deviceId ?? newMediaId();
    final answer = await media.send(
      'POST',
      '${dialect.prefix}/Users/AuthenticateByName',
      headers: {
        ..._json,
        ...dialect.headers(_app, deviceId: deviceId),
      },
      json: {'Username': username, 'Pw': password},
    );
    if (answer.statusCode == 401) {
      throw const MediaServerCredentialsRefused();
    }
    checkMediaStatus(answer, signedIn: false);
    if (mediaJson(answer)
        case {
          'AccessToken': String token,
          'ServerId': String answeringId,
          'User': {'Id': String userId},
        }
        when answeringId == serverId) {
      return MediaServerRecord(
        id: again?.id ?? newMediaId(),
        kind: dialect.kind,
        name: name,
        serverId: serverId,
        addresses: [address],
        deviceId: deviceId,
        userId: userId,
        token: token,
      );
    }
    throw const FormatException('Not a sign-in');
  }

  /// The dialect, id, name and version a server's public info names.
  (JellyfinDialect, String, String, String) _server(http.Response info) {
    if (info.statusCode == 200) {
      final json = mediaJsonOrNull(info);
      if (json
          case {
            'Id': String id,
            'ServerName': String name,
            'Version': String version,
          }
          when id.isNotEmpty) {
        // Jellyfin names its product; Emby leaves the field out.
        final dialect = switch (json['ProductName']) {
          'Jellyfin Server' => JellyfinDialect.jellyfin,
          null => JellyfinDialect.emby,
          _ => null,
        };
        if (dialect != null) {
          return (dialect, id, name, version);
        }
      }
    }
    throw const NotThatMediaServer();
  }
}

/// A Jellyfin or an Emby server, signed in as its record says.
class JellyfinServer implements MediaServer {
  JellyfinServer(
    this.record,
    this._client,
    this._app, {
    PlayerCapabilities? capabilities,
  }) : capabilities = capabilities ?? capabilitiesFor(defaultTargetPlatform),
       dialect = JellyfinDialect.of(record.kind),
       _media = MediaHttp(_client, record.addresses.first);

  final MediaServerRecord record;
  final JellyfinDialect dialect;
  final PlayerCapabilities capabilities;
  final http.Client _client;
  final MediaClient _app;
  final MediaHttp _media;

  static const _pageSize = 200;

  String get _userId =>
      record.userId ?? (throw StateError('A record without its user.'));

  String get _token => record.token ?? (throw const MediaServerSignedOut());

  Map<String, String> get _signIn => dialect.headers(
    _app,
    deviceId: record.deviceId,
    userId: record.userId,
    token: _token,
  );

  String _path(String route) => '${dialect.prefix}$route';

  @override
  bool get converts => true;

  @override
  bool get hasRatings => true;

  @override
  bool get hasScores => false;

  @override
  Future<List<MediaLibrary>> libraries() async {
    final answer = await _get(
      switch (dialect) {
        JellyfinDialect.jellyfin => '/UserViews',
        JellyfinDialect.emby => '/Users/$_userId/Views',
      },
      query: dialect == JellyfinDialect.jellyfin
          ? dialect.user(_userId)
          : const {},
    );
    return [
      for (final view in _itemsOf(answer))
        if (view case {
          'Id': String id,
          'Name': String name,
          'CollectionType': 'movies' || 'tvshows',
        })
          MediaLibrary(
            id: id,
            name: name,
            kind: view['CollectionType'] == 'movies'
                ? MediaLibraryKind.movies
                : MediaLibraryKind.shows,
            image: _imageOf(view),
          ),
    ];
  }

  @override
  Future<List<MediaItem>> items(
    MediaLibrary library, {
    MediaListing listing = const MediaListing(),
  }) async {
    final route = switch (dialect) {
      JellyfinDialect.jellyfin => '/Items',
      JellyfinDialect.emby => '/Users/$_userId/Items',
    };
    final found = <MediaItem>[];
    for (var start = 0; ; start += _pageSize) {
      final answer = await _get(
        route,
        query: {
          if (dialect == JellyfinDialect.jellyfin) ...dialect.user(_userId),
          ..._named({
            'parentId': library.id,
            'includeItemTypes': library.kind == MediaLibraryKind.movies
                ? 'Movie'
                : 'Series',
            'recursive': 'true',
            // Ties fall back to the name, as the server's own apps break them.
            'sortBy': switch (listing.order) {
              MediaOrder.name => 'SortName',
              MediaOrder.year => 'ProductionYear,SortName',
              // It has no scores of its users', so their order is never offered.
              MediaOrder.added || MediaOrder.myScore => 'DateCreated,SortName',
              MediaOrder.rating => 'CommunityRating,SortName',
              MediaOrder.latestEpisode => 'DateLastContentAdded,SortName',
            },
            'sortOrder': listing.descending ? 'Descending' : 'Ascending',
            'filters': ?switch (listing.watched) {
              WatchedFilter.all => null,
              WatchedFilter.unwatched => 'IsUnplayed',
              WatchedFilter.watched => 'IsPlayed',
            },
            'genreIds': ?listing.genre?.id,
            'startIndex': '$start',
            'limit': '$_pageSize',
            'fields': 'ProductionYear,RunTimeTicks,RecursiveItemCount,SortName',
            'enableImageTypes': 'Primary',
            'imageTypeLimit': '1',
            'enableUserData': 'true',
          }),
        },
      );
      final page = _itemsOf(answer);
      found.addAll(page.map(_item).nonNulls);
      final total = switch (answer) {
        {'TotalRecordCount': int total} => total,
        _ => 0,
      };
      if (page.isEmpty || start + page.length >= total) {
        return found;
      }
    }
  }

  @override
  Future<MediaFilterValues> filterValues(MediaLibrary library) async {
    final answer = await _get(
      '/Genres',
      query: _named({'parentId': library.id, 'userId': _userId}),
    );
    return MediaFilterValues(
      genres: [
        for (final genre in _itemsOf(answer))
          if (genre case {'Id': String id, 'Name': String name})
            MediaGenre(id: id, name: name),
      ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
    );
  }

  @override
  Future<List<MediaCollection>> collections(MediaLibrary library) async =>
      const [];

  @override
  Future<List<MediaItem>> collectionItems(MediaCollection collection) async =>
      const [];

  @override
  Future<List<MediaItem>> seasons(MediaItem show) async {
    final answer = await _get(
      '/Shows/${show.id}/Seasons',
      query: {
        ...dialect.user(_userId),
        ..._named({'enableUserData': 'true', 'fields': 'RecursiveItemCount'}),
      },
    );
    return _itemsOf(answer).map(_item).nonNulls.toList();
  }

  @override
  Future<List<MediaItem>> episodes(MediaItem season) => _episodes(
    season.showId ?? (throw ArgumentError('A season without its show.')),
    seasonId: season.id,
  );

  @override
  Future<List<MediaItem>> allEpisodes(MediaItem show) => _episodes(show.id);

  /// Show [showId]'s episodes, all of them or [seasonId]'s.
  Future<List<MediaItem>> _episodes(String showId, {String? seasonId}) async {
    final answer = await _get(
      '/Shows/$showId/Episodes',
      query: {
        ...dialect.user(_userId),
        ..._named({
          'seasonId': ?seasonId,
          'enableUserData': 'true',
          'fields': 'RunTimeTicks',
        }),
      },
    );
    return _itemsOf(answer).map(_item).nonNulls.toList();
  }

  @override
  Future<MediaItem?> nextUp(MediaItem show) async {
    final answer = await _get(
      '/Shows/NextUp',
      query: {
        ...dialect.user(_userId),
        ..._named({
          'seriesId': show.id,
          'enableUserData': 'true',
          'fields': 'RunTimeTicks',
          'limit': '1',
        }),
      },
    );
    return _itemsOf(answer).map(_item).nonNulls.firstOrNull;
  }

  @override
  Future<List<MediaItem>> continueWatching() async {
    final query = _named({
      'enableUserData': 'true',
      'fields': 'RunTimeTicks',
      'limit': '$continueWatchingLimit',
    });
    final answers = await Future.wait([
      _get(
        switch (dialect) {
          JellyfinDialect.jellyfin => '/UserItems/Resume',
          JellyfinDialect.emby => '/Users/$_userId/Items/Resume',
        },
        query: {
          if (dialect == JellyfinDialect.jellyfin) ...dialect.user(_userId),
          ...query,
          ..._named({'mediaTypes': 'Video'}),
        },
      ),
      _get('/Shows/NextUp', query: {...dialect.user(_userId), ...query}),
    ]);
    // Emby's Resume holds the episodes next up too: each shows once, where it comes first.
    final listed = <String>{};
    return [
      for (final answer in answers)
        for (final item in _itemsOf(answer).map(_item).nonNulls)
          if (listed.add(item.id)) item,
    ];
  }

  @override
  Future<void> setPlayed(MediaItem item, {required bool played}) => _send(
    played ? 'POST' : 'DELETE',
    switch (dialect) {
      JellyfinDialect.jellyfin => '/UserPlayedItems/${item.id}',
      JellyfinDialect.emby => '/Users/$_userId/PlayedItems/${item.id}',
    },
    query: dialect == JellyfinDialect.jellyfin
        ? dialect.user(_userId)
        : const {},
    // Emby was recorded taking its POST with a JSON body, as its own apps send it.
    body: dialect == JellyfinDialect.emby && played ? const {} : null,
  );

  @override
  Future<MediaDetails> details(MediaItem item) async {
    final answer = await _get(
      switch (dialect) {
        JellyfinDialect.jellyfin => '/Items/${item.id}',
        JellyfinDialect.emby => '/Users/$_userId/Items/${item.id}',
      },
      query: dialect == JellyfinDialect.jellyfin
          ? dialect.user(_userId)
          : const {},
    );
    if (answer is! Map<String, Object?>) {
      throw const FormatException('Not an item');
    }
    final details =
        _item(answer) ?? (throw const FormatException('Not a video'));
    final playable =
        details.kind == MediaItemKind.movie ||
        details.kind == MediaItemKind.episode;
    final status = switch (answer['Status']) {
      'Continuing' => ShowStatus.running,
      'Ended' => ShowStatus.ended,
      _ => null,
    };
    return MediaDetails(
      item: details,
      summary: _text(answer['Overview']),
      segments: switch ((details.kind, dialect)) {
        (MediaItemKind.show || MediaItemKind.season, _) => const [],
        (_, JellyfinDialect.jellyfin) => await _segments(item.id),
        (_, JellyfinDialect.emby) => _markers(answer, details.length),
      },
      tagline: _texts(answer['Taglines']).firstOrNull,
      genres: _texts(answer['Genres']),
      studios: [
        for (final studio in _maps(answer['Studios'])) ?_text(studio['Name']),
      ],
      contentRating: _text(answer['OfficialRating']),
      ratings: [
        // Both servers fill the critics' rating from Rotten Tomatoes, as a percentage.
        if (answer['CriticRating'] case final num score)
          MediaRating(
            kind: RatingKind.critic,
            score: score / 10,
            source: RatingSource.rottenTomatoes,
          ),
        if (answer['CommunityRating'] case final num score)
          MediaRating(kind: RatingKind.audience, score: score.toDouble()),
      ],
      premiered: _day(answer['PremiereDate']),
      endYear: status == ShowStatus.running
          ? null
          : _day(answer['EndDate'])?.year,
      status: status,
      people: [for (final person in _maps(answer['People'])) ?_person(person)],
      chapters: _chapters(answer, details.id),
      file: playable ? _file(answer) : null,
    );
  }

  MediaPerson? _person(Map<String, Object?> json) =>
      switch (_text(json['Name'])) {
        final name? => MediaPerson(
          name: name,
          kind: switch (json['Type']) {
            'Actor' => PersonKind.actor,
            'GuestStar' => PersonKind.guestStar,
            'Director' => PersonKind.director,
            'Writer' => PersonKind.writer,
            'Producer' => PersonKind.producer,
            _ => PersonKind.other,
          },
          role: _text(json['Role']),
          image: switch (json) {
            {'Id': final String id, 'PrimaryImageTag': final String tag} =>
              _picture(id, 'Primary', tag),
            _ => null,
          },
        ),
        null => null,
      };

  /// An item's chapters; Emby's own markers for its intro and credits among them are left out.
  List<MediaChapter> _chapters(Map<String, Object?> item, String itemId) => [
    for (final (position, chapter) in switch (item['Chapters']) {
      final List<Object?> chapters => chapters.indexed,
      _ => const <(int, Object?)>[],
    })
      if (chapter
          case {'StartPositionTicks': final int start} &&
              final Map<String, Object?> json
          when (json['MarkerType'] ?? 'Chapter') == 'Chapter')
        MediaChapter(
          start: _ticks(start),
          title: _text(json['Name']),
          // A chapter's picture is numbered by its place in the whole list, Emby's markers counted.
          image: switch (json['ImageTag']) {
            final String tag => _picture(itemId, 'Chapter/$position', tag),
            _ => null,
          },
        ),
  ];

  /// The file of the item's first version, the one the server plays unless asked for another.
  MediaFile? _file(Map<String, Object?> item) {
    final source = _maps(item['MediaSources']).firstOrNull;
    if (source == null) {
      return null;
    }
    final streams = _maps(source['MediaStreams']);
    final video = streams
        .where((stream) => stream['Type'] == 'Video')
        .firstOrNull;
    final audio = streams.where((stream) => stream['Type'] == 'Audio').toList();
    final defaultAudio =
        audio
            .where(
              (stream) => stream['Index'] == source['DefaultAudioStreamIndex'],
            )
            .firstOrNull ??
        audio.where((stream) => stream['IsDefault'] == true).firstOrNull ??
        audio.firstOrNull;
    return MediaFile(
      container: _text(source['Container']),
      videoCodec: _text(video?['Codec']),
      width: _int(video?['Width']),
      height: _int(video?['Height']),
      hdr: video == null ? null : _hdr(video),
      bitrate: _int(source['Bitrate']),
      audioCodec: _text(defaultAudio?['Codec']),
      channels: _int(defaultAudio?['Channels']),
      audioLanguages: {
        for (final stream in audio)
          if (_text(stream['Language']) case final language?
              when language != 'und')
            language,
      }.toList(),
    );
  }

  /// Jellyfin's intro and outro, which a plugin finds; a server without the route has none.
  Future<List<MediaSegment>> _segments(String itemId) async {
    final response = await _media.send(
      'GET',
      _path(
        '/MediaSegments/$itemId?includeSegmentTypes=Intro&includeSegmentTypes=Outro',
      ),
      headers: {..._json, ..._signIn},
    );
    if (response.statusCode == 404) {
      return const [];
    }
    checkMediaStatus(response);
    return [
      for (final segment in _itemsOf(mediaJson(response)))
        if (segment
            case {
              'Type': 'Intro' || 'Outro',
              'StartTicks': int start,
              'EndTicks': int end,
            }
            when end > start)
          MediaSegment(
            segment['Type'] == 'Intro'
                ? SegmentKind.intro
                : SegmentKind.credits,
            _ticks(start),
            _ticks(end),
          ),
    ];
  }

  /// Emby's intro and credits, which it marks among the chapters; the credits run to the end.
  List<MediaSegment> _markers(Map<String, Object?> item, Duration? length) {
    Duration? at(String type) => switch (item['Chapters']) {
      final List<Object?> chapters =>
        chapters
            .map(
              (chapter) => switch (chapter) {
                {
                  'MarkerType': final String marker,
                  'StartPositionTicks': int start,
                }
                    when marker == type =>
                  _ticks(start),
                _ => null,
              },
            )
            .nonNulls
            .firstOrNull,
      _ => null,
    };
    final (introStart, introEnd, credits) = (
      at('IntroStart'),
      at('IntroEnd'),
      at('CreditsStart'),
    );
    return [
      if (introStart != null && introEnd != null && introEnd > introStart)
        MediaSegment(SegmentKind.intro, introStart, introEnd),
      if (credits != null && length != null && length > credits)
        MediaSegment(SegmentKind.credits, credits, length),
    ];
  }

  @override
  Future<Playback> playback(
    MediaItem item, {
    int? maxBitrate,
    int? audioIndex,
    int? subtitleIndex,
    String? sourceId,
    Duration start = Duration.zero,
    bool convert = false,
  }) async {
    // Jellyfin keeps bitrates as 32-bit numbers: their largest is the original, whatever it is.
    final asked = maxBitrate ?? 0x7fffffff;
    final bitrate = convert ? math.min(asked, convertedBitrate) : asked;
    final answer = await _send(
      'POST',
      '/Items/${item.id}/PlaybackInfo',
      query: dialect.user(_userId),
      body: {
        'UserId': _userId,
        'DeviceProfile': jellyfinDeviceProfile(
          capabilities,
          maxBitrate: bitrate,
          maxWidth: convert ? convertedWidth : null,
        ),
        'MaxStreamingBitrate': bitrate,
        // The stream always starts at the beginning, so the player can seek anywhere in it.
        'StartTimeTicks': 0,
        // Both servers apply the track numbers only to the version they name.
        'MediaSourceId': ?sourceId,
        'AudioStreamIndex': ?audioIndex,
        // -1 asks for none: the player shows the subtitles it can itself.
        'SubtitleStreamIndex': subtitleIndex ?? -1,
        'EnableDirectPlay': !convert,
        'EnableDirectStream': !convert,
        'EnableTranscoding': true,
        // Else the server may convert the sound alone.
        if (convert) 'AllowVideoStreamCopy': false,
        'AutoOpenLiveStream': true,
      },
    );
    if (answer case {'ErrorCode': final String reason}) {
      throw MediaServerRefusedPlayback(reason);
    }
    if (answer case {
      'PlaySessionId': String sessionId,
      'MediaSources': [Map<String, Object?> source, ...],
    }) {
      return _playback(
        item,
        sessionId,
        source,
        audioIndex,
        subtitleIndex,
        convert: convert,
      );
    }
    throw const FormatException('Not a playback answer');
  }

  Playback _playback(
    MediaItem item,
    String sessionId,
    Map<String, Object?> source,
    int? askedAudio,
    int? askedSubtitle, {
    required bool convert,
  }) {
    final sourceId = switch (source['Id']) {
      final String id => id,
      _ => throw const FormatException('A media source without an id'),
    };
    final direct = !convert && source['SupportsDirectPlay'] == true;
    final transcodingUrl = source['TranscodingUrl'];
    final String path;
    if (direct) {
      path = switch (source['DirectStreamUrl']) {
        // Emby names the file's address itself.
        final String url => _withoutKey(url),
        _ => Uri(
          path: '${dialect.prefix}/Videos/${item.id}/stream',
          queryParameters: {
            'static': 'true',
            'mediaSourceId': sourceId,
            'deviceId': record.deviceId,
            'playSessionId': sessionId,
            if (source['ETag'] case final String tag) 'tag': tag,
          },
        ).toString(),
      };
    } else if (transcodingUrl is String) {
      path = _withoutKey(transcodingUrl);
    } else {
      throw const MediaServerRefusedPlayback(null);
    }
    final streams = [
      for (final stream in switch (source['MediaStreams']) {
        final List<Object?> streams => streams,
        _ => const <Object?>[],
      })
        if (stream case {'Index': int _, 'Type': String _})
          stream as Map<String, Object?>,
    ];
    final transcodedAudio = switch (Uri.tryParse(path)
        ?.queryParameters['AudioStreamIndex']) {
      final String index => int.tryParse(index),
      null => null,
    };
    final audioIndex = direct
        ? askedAudio ?? _int(source['DefaultAudioStreamIndex'])
        : transcodedAudio ??
              askedAudio ??
              _int(source['DefaultAudioStreamIndex']);
    final audio = _tracks(streams, 'Audio', direct: direct, chosen: audioIndex);
    final subtitles = _tracks(
      streams,
      'Subtitle',
      direct: direct,
      chosen: askedSubtitle,
    );
    final serverSubtitle = _int(source['DefaultSubtitleStreamIndex']);
    final subtitleIndex =
        askedSubtitle ??
        subtitles
            .where(
              (track) =>
                  track.index == serverSubtitle && track.place is! NewSession,
            )
            .firstOrNull
            ?.index;
    return Playback(
      itemId: item.id,
      origin: _media.origin,
      path: path,
      headers: _signIn,
      transcoding: !direct,
      conversionReasons: direct
          ? const {}
          : convert
          ? const {ConversionReason.device}
          : _conversionReasons(source['TranscodeReasons'], path),
      sessionId: sessionId,
      sourceId: sourceId,
      length: switch (source['RunTimeTicks']) {
        final int ticks => _ticks(ticks),
        _ => item.length,
      },
      audio: audio,
      subtitles: subtitles,
      audioIndex: audio.any((track) => track.index == audioIndex)
          ? audioIndex
          : null,
      subtitleIndex: subtitleIndex,
    );
  }

  /// The [type] tracks of [streams] and where the player finds each: in a file played as it is,
  /// the streams inside it count in the file's order, as libmpv counts them, beside the files
  /// the server delivers on their own; a converted stream holds only the audio [chosen].
  List<PlaybackTrack> _tracks(
    List<Map<String, Object?>> streams,
    String type, {
    required bool direct,
    required int? chosen,
  }) {
    final ofType = streams.where((stream) => stream['Type'] == type).toList()
      ..sort((a, b) => (a['Index']! as int).compareTo(b['Index']! as int));
    final tracks = <PlaybackTrack>[];
    var inFile = 0;
    for (final stream in ofType) {
      final index = stream['Index']! as int;
      final TrackPlace place;
      if (direct && stream['IsExternal'] != true) {
        // Every track inside the file counts, an image subtitle the player can't show too.
        inFile++;
        place = type == 'Audio' || stream['DeliveryMethod'] == 'Embed'
            ? InStream(inFile)
            : _fileOrNew(stream);
      } else if (type == 'Audio') {
        place = !direct && index == chosen
            ? const InStream(1)
            : const NewSession();
      } else if (stream['DeliveryMethod'] == 'Encode' && index == chosen) {
        place = const InPicture();
      } else {
        place = _fileOrNew(stream);
      }
      tracks.add(
        PlaybackTrack(
          index: index,
          title: switch (stream['DisplayTitle']) {
            final String title when title.isNotEmpty => title,
            _ => '$index',
          },
          language: switch (stream['Language']) {
            final String language when language.isNotEmpty => language,
            _ => null,
          },
          place: place,
          name: _text(stream['Title']),
          codec: _text(stream['Codec']),
          channels: _int(stream['Channels']),
          isDefault: stream['IsDefault'] == true,
          forced: stream['IsForced'] == true,
          hearingImpaired: stream['IsHearingImpaired'] == true,
          isExternal: stream['IsExternal'] == true,
        ),
      );
    }
    return tracks;
  }

  /// The reasons for a conversion the source lists, or its address names: Jellyfin and Emby name
  /// them by the limit of the player's they meet, such as `ContainerBitrateExceedsLimit`.
  static Set<ConversionReason> _conversionReasons(Object? listed, String path) {
    final names = [
      if (listed case final List<Object?> listed) ...listed.whereType<String>(),
      ...?Uri.tryParse(path)?.queryParameters['TranscodeReasons']?.split(','),
    ];
    return {
      for (final name in names)
        ?switch (name) {
          _ when name.contains('Bitrate') => ConversionReason.quality,
          _ when name.startsWith('Container') => ConversionReason.container,
          _ when name.startsWith('Subtitle') => ConversionReason.subtitle,
          _ when name.contains('Audio') => ConversionReason.audio,
          _ when name.contains('Video') || name.startsWith('RefFrames') =>
            ConversionReason.video,
          _ => null,
        },
    };
  }

  TrackPlace _fileOrNew(Map<String, Object?> stream) =>
      switch ((stream['DeliveryMethod'], stream['DeliveryUrl'])) {
        ('External', final String url) => SubtitleFile(_withoutKey(url)),
        _ => const NewSession(),
      };

  @override
  Future<void> report(
    Playback playback,
    PlaybackEvent event,
    Duration position,
  ) async {
    final ids = {
      'ItemId': playback.itemId,
      'MediaSourceId': ?playback.sourceId,
      'PlaySessionId': playback.sessionId,
      'PositionTicks': position.inMicroseconds * 10,
    };
    final (route, body) = switch (event) {
      PlaybackEvent.started => (
        '/Sessions/Playing',
        {...ids, ..._playState(playback, paused: false)},
      ),
      PlaybackEvent.progress || PlaybackEvent.paused => (
        '/Sessions/Playing/Progress',
        {
          ...ids,
          ..._playState(playback, paused: event == PlaybackEvent.paused),
        },
      ),
      PlaybackEvent.stopped => ('/Sessions/Playing/Stopped', ids),
    };
    await _send('POST', route, body: body);
  }

  Map<String, Object> _playState(Playback playback, {required bool paused}) => {
    'IsPaused': paused,
    'CanSeek': true,
    'PlayMethod': playback.transcoding ? 'Transcode' : 'DirectPlay',
  };

  @override
  Future<void> stopTranscode(Playback playback) => _send(
    'DELETE',
    '/Videos/ActiveEncodings',
    query: _named({
      'deviceId': record.deviceId,
      'playSessionId': playback.sessionId,
    }),
  );

  @override
  Future<http.StreamedResponse> fetch(
    Playback playback,
    String method,
    String path, {
    String? range,
    Future<void>? abort,
  }) =>
      openPlayback(_client, playback, method, path, range: range, abort: abort);

  @override
  Future<Uint8List> image(String path, {required int width}) async {
    final response = await _media.send(
      'GET',
      path,
      query: _named({'maxWidth': '$width', 'quality': '90'}),
      headers: {'accept': 'image/*', ..._signIn},
    );
    checkMediaStatus(response);
    if (!(response.headers['content-type'] ?? '').startsWith('image/')) {
      throw const FormatException('Not a picture');
    }
    return response.bodyBytes;
  }

  @override
  Future<void> signOut() async {
    final response = await _media.send(
      'POST',
      _path('/Sessions/Logout'),
      headers: {..._json, ..._signIn},
    );
    // A sign-in the server no longer takes has ended already.
    if (response.statusCode != 401) {
      checkMediaStatus(response);
    }
  }

  /// [query]'s names as the dialect writes them: Jellyfin's in camelCase, Emby's in PascalCase.
  Map<String, String> _named(Map<String, String> query) => switch (dialect) {
    JellyfinDialect.jellyfin => query,
    JellyfinDialect.emby => {
      for (final MapEntry(:key, :value) in query.entries)
        '${key[0].toUpperCase()}${key.substring(1)}': value,
    },
  };

  Future<Object?> _get(String route, {Map<String, String> query = const {}}) =>
      _send('GET', route, query: query);

  Future<Object?> _send(
    String method,
    String route, {
    Map<String, String> query = const {},
    Object? body,
  }) async {
    final response = await _media.send(
      method,
      _path(route),
      query: query,
      headers: {..._json, ..._signIn},
      json: body,
    );
    checkMediaStatus(response);
    return response.bodyBytes.isEmpty ? null : mediaJson(response);
  }

  /// An item from a list, or null for a kind of item the app doesn't show.
  MediaItem? _item(Map<String, Object?> json) {
    if (json case {
      'Id': String id,
      'Name': String title,
      'Type': String type,
    }) {
      final kind = switch (type) {
        'Movie' => MediaItemKind.movie,
        'Series' => MediaItemKind.show,
        'Season' => MediaItemKind.season,
        'Episode' => MediaItemKind.episode,
        _ => null,
      };
      if (kind == null) {
        return null;
      }
      final user = switch (json['UserData']) {
        final Map<String, Object?> data => data,
        _ => const <String, Object?>{},
      };
      final episodes = _int(json['RecursiveItemCount']);
      final unwatched = _int(user['UnplayedItemCount']);
      final position = _int(user['PlaybackPositionTicks']);
      return MediaItem(
        id: id,
        kind: kind,
        title: title,
        sortTitle: _text(json['SortName']),
        year: _int(json['ProductionYear']),
        number: _int(json['IndexNumber']),
        season: _int(json['ParentIndexNumber']),
        showId: switch (json['SeriesId']) {
          final String id => id,
          _ => null,
        },
        showTitle: switch (json['SeriesName']) {
          final String name => name,
          _ => null,
        },
        length: switch (json['RunTimeTicks']) {
          final int ticks when ticks > 0 => _ticks(ticks),
          _ => null,
        },
        position: position != null && position > 0 ? _ticks(position) : null,
        played: user['Played'] == true,
        episodes: episodes != null && episodes > 0 ? episodes : null,
        watched: episodes != null && episodes > 0 && unwatched != null
            ? (episodes - unwatched).clamp(0, episodes)
            : null,
        image: _imageOf(json),
        backdrop: _backdropOf(json),
      );
    }
    return null;
  }

  String? _imageOf(Map<String, Object?> json) => switch (json) {
    {'Id': String id, 'ImageTags': {'Primary': String tag}} => _picture(
      id,
      'Primary',
      tag,
    ),
    _ => null,
  };

  /// Its wide picture: the thumb, which the servers make for rows of wide cards, else its first
  /// backdrop.
  String? _backdropOf(Map<String, Object?> json) => switch (json) {
    {'Id': String id, 'ImageTags': {'Thumb': String tag}} => _picture(
      id,
      'Thumb',
      tag,
    ),
    {'Id': String id, 'BackdropImageTags': [String tag, ...]} => _picture(
      id,
      'Backdrop',
      tag,
    ),
    _ => null,
  };

  /// The path of item [id]'s picture of [type]; the [tag] names its version, so a changed picture
  /// is fetched anew.
  String _picture(String id, String type, String tag) => Uri(
    path: _path('/Items/$id/Images/$type'),
    queryParameters: {'tag': tag},
  ).toString();
}

/// The name both servers give a video's high dynamic range: Jellyfin's in `VideoRangeType`,
/// Emby's in `ExtendedVideoType`; plain HDR when either's `VideoRange` says only that it isn't SDR.
String? _hdr(Map<String, Object?> video) =>
    switch ((video['VideoRangeType'], video['ExtendedVideoType'])) {
      ('HDR10', _) || (_, 'Hdr10') => 'HDR10',
      ('HDR10Plus', _) || (_, 'Hdr10Plus') => 'HDR10+',
      ('HLG', _) || (_, 'HyperLogGamma') => 'HLG',
      (_, 'DolbyVision') => 'Dolby Vision',
      (final String range, _)
          when range.startsWith('DOVI') && range != 'DOVIInvalid' =>
        'Dolby Vision',
      // Emby writes its range as a name of its own, such as `HDR 10`.
      _ => switch (video['VideoRange']) {
        'SDR' || 'Unknown' || null || '' => null,
        _ => 'HDR',
      },
    };

/// A text a server sent, trimmed; null when it sent none or only spaces.
String? _text(Object? value) => switch (value) {
  final String text when text.trim().isNotEmpty => text.trim(),
  _ => null,
};

List<String> _texts(Object? value) => switch (value) {
  final List<Object?> values => [for (final value in values) ?_text(value)],
  _ => const [],
};

List<Map<String, Object?>> _maps(Object? value) => switch (value) {
  final List<Object?> values => [
    for (final value in values)
      if (value is Map<String, Object?>) value,
  ],
  _ => const [],
};

/// The day of a date both servers send as midnight UTC, such as `1968-10-04T00:00:00.0000000Z`.
DateTime? _day(Object? value) => switch (value) {
  final String text => switch (DateTime.tryParse(text)?.toUtc()) {
    final date? => DateTime.utc(date.year, date.month, date.day),
    null => null,
  },
  _ => null,
};

/// A list answer's items.
List<Map<String, Object?>> _itemsOf(Object? answer) => switch (answer) {
  {'Items': final List<Object?> items} => [
    for (final item in items)
      if (item is Map<String, Object?>) item,
  ],
  _ => throw const FormatException('Not a list of items'),
};

/// Takes out the key both servers write into the addresses they hand out, which the proxy sends
/// as a header instead.
String _withoutKey(String url) {
  final parsed = Uri.parse(url);
  final query = [
    for (final part in parsed.query.split('&'))
      if (part.isNotEmpty &&
          !const {'apikey', 'api_key'}.contains(
            Uri.decodeQueryComponent(part.split('=').first).toLowerCase(),
          ))
        part,
  ].join('&');
  return Uri(path: parsed.path, query: query.isEmpty ? null : query).toString();
}

/// Whether [version] — such as `10.10.3` or `4.9.1.80` — is [oldest] or newer.
bool _atLeast(String version, List<int> oldest) {
  final parts = [
    for (final part in version.split('.'))
      int.tryParse(RegExp(r'^\d+').stringMatch(part) ?? '') ?? 0,
  ];
  for (var i = 0; i < oldest.length; i++) {
    final part = i < parts.length ? parts[i] : 0;
    if (part != oldest[i]) {
      return part > oldest[i];
    }
  }
  return true;
}

/// A duration in .NET's ticks of 100 ns.
Duration _ticks(int ticks) => Duration(microseconds: ticks ~/ 10);

int? _int(Object? value) => value is int ? value : null;
