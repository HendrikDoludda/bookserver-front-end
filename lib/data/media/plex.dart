import 'dart:async';
import 'dart:math' as math;

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/media/capabilities.dart';
import 'package:bookserver/data/media/media_http.dart';
import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/media/media_server.dart';
import 'package:bookserver/data/server_address.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Where an account signs in and its token ends.
final plexTv = Uri.https('plex.tv');

/// Where an account's servers are listed.
final plexClients = Uri.https('clients.plex.tv');

const _json = {'accept': 'application/json'};

/// The headers that name the app to Plex as [clientId]. The device's name goes in the query
/// instead ([_device]).
Map<String, String> _named(MediaClient app, String clientId) => {
  'x-plex-product': MediaClient.name,
  'x-plex-version': MediaClient.version,
  'x-plex-client-identifier': clientId,
  'x-plex-platform': switch (app.platform) {
    'macos' => 'macOS',
    'ios' => 'iOS',
    'android' => 'Android',
    'windows' => 'Windows',
    'linux' => 'Linux',
    final other => other,
  },
};

// Dart sends only ASCII in a header, and Plex shows a percent-encoded value as it is; it reads its
// headers from the query too, in UTF-8.
Map<String, String> _device(MediaClient app) => {
  'X-Plex-Device-Name': app.deviceName,
};

/// A code to type at plex.tv/link, which signs the app in to the account that types it.
@immutable
class PlexPin {
  const PlexPin({
    required this.id,
    required this.code,
    required this.expiresIn,
  });

  /// plex.tv's id for the code, which the app checks it by.
  final int id;

  /// What the user types.
  final String code;

  /// How long the code is good for.
  final Duration expiresIn;
}

/// The plex.tv code ran out before anyone typed it in.
class PlexCodeExpired implements Exception {
  const PlexCodeExpired();

  @override
  String toString() => 'PlexCodeExpired()';
}

/// A Plex Media Server the account has, its own or shared with it, as plex.tv lists it.
@immutable
class PlexResource {
  const PlexResource({
    required this.name,
    required this.serverId,
    required this.owned,
    required this.token,
    required this.addresses,
  });

  final String name;

  /// Its `machineIdentifier`.
  final String serverId;

  /// Whether the account owns it, rather than having it shared with it.
  final bool owned;

  /// The token this server takes for the account, and the only one it gets.
  final String token;

  /// The origins the app may reach it at: on the home network first, then over the internet, then
  /// through Plex's relay. None when it offers no address the app may use.
  final List<Uri> addresses;
}

/// Signs in to a Plex account with a code typed at plex.tv/link, and lists its servers.
class PlexSignIn {
  PlexSignIn(
    this._client,
    this._app, {
    required this.allowHttp,
    Future<void> Function()? wait,
  }) : _wait = wait ?? _aSecond;

  // Plex asks to be checked once a second.
  static Future<void> _aSecond() =>
      Future<void>.delayed(const Duration(seconds: 1));

  final http.Client _client;
  final MediaClient _app;

  /// Whether a server's `http://` addresses count, as a book server's do in a debug build.
  final bool allowHttp;

  /// Waits between two checks of a code.
  final Future<void> Function() _wait;

  /// A new code for the app [clientId] — the id it signs in to Plex with, which checking the code
  /// and the servers added with it keep.
  Future<PlexPin> start({required String clientId}) async {
    final response = await MediaHttp(_client, plexTv).send(
      'POST',
      '/api/v2/pins',
      query: _device(_app),
      headers: {..._json, ..._named(_app, clientId)},
    );
    checkMediaStatus(response, signedIn: false);
    // The answer also locates the device by its IP address: nothing else of it is read.
    if (mediaJson(response)
        case {'id': int id, 'code': String code, 'expiresIn': int seconds}
        when code.isNotEmpty) {
      return PlexPin(
        id: id,
        code: code,
        expiresIn: Duration(seconds: seconds),
      );
    }
    throw const FormatException('Not a sign-in code');
  }

  /// The account's token once someone typed [pin]'s code at plex.tv/link, checked once a second;
  /// null once [stopped] says so. Throws [PlexCodeExpired] when the code runs out first.
  Future<String?> token(
    PlexPin pin, {
    required String clientId,
    required bool Function() stopped,
  }) async {
    // Each check waits a second first, so as many checks as the code has seconds outlast it.
    for (var check = 0; check <= pin.expiresIn.inSeconds; check++) {
      await _wait();
      if (stopped()) {
        return null;
      }
      final http.Response response;
      try {
        response = await MediaHttp(_client, plexTv).send(
          'GET',
          '/api/v2/pins/${pin.id}',
          query: _device(_app),
          headers: {..._json, ..._named(_app, clientId)},
        );
      } on ConnectionException {
        continue;
      }
      if (response.statusCode == 404) {
        throw const PlexCodeExpired();
      }
      checkMediaStatus(response, signedIn: false);
      if (mediaJson(response) case {'authToken': final String token}
          when token.isNotEmpty) {
        return token;
      }
    }
    throw const PlexCodeExpired();
  }

  /// The Plex Media Servers of the account [accountToken] signs in to.
  Future<List<PlexResource>> servers({
    required String accountToken,
    required String clientId,
  }) async {
    final response = await MediaHttp(_client, plexClients).send(
      'GET',
      '/api/v2/resources',
      query: {'includeHttps': '1', 'includeRelay': '1', 'includeIPv6': '1'},
      headers: {
        ..._json,
        ..._named(_app, clientId),
        'x-plex-token': accountToken,
      },
    );
    checkMediaStatus(response);
    return switch (mediaJson(response)) {
      final List<Object?> devices => devices.map(_server).nonNulls.toList(),
      _ => throw const FormatException('Not a list of servers'),
    };
  }

  PlexResource? _server(Object? device) {
    if (device
        case {
          'name': String name,
          'clientIdentifier': String serverId,
          'provides': String provides,
          'accessToken': String token,
          'connections': List<Object?> connections,
        }
        when serverId.isNotEmpty &&
            token.isNotEmpty &&
            provides.split(',').contains('server')) {
      return PlexResource(
        name: name,
        serverId: serverId,
        owned: device['owned'] == true,
        token: token,
        addresses: _addresses(connections),
      );
    }
    return null;
  }

  /// The connections the app may use, as origins: local, then remote, then relayed — the relay's
  /// bandwidth is limited — each group `https://` first, else in plex.tv's order.
  List<Uri> _addresses(List<Object?> connections) {
    final ranked = <(int, int, Uri)>[];
    for (final (order, connection) in connections.indexed) {
      if (connection case {'uri': String uri}) {
        try {
          final origin = parseServerAddress(uri, allowHttp: allowHttp);
          final group = connection['relay'] == true
              ? 2
              : connection['local'] == true
              ? 0
              : 1;
          final rank = group * 2 + (origin.scheme == 'https' ? 0 : 1);
          ranked.add((rank, order, origin));
        } on AddressException {
          // Not an address the app may send a token to.
        }
      }
    }
    ranked.sort(
      (a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2),
    );
    return List.unmodifiable({for (final (_, _, origin) in ranked) origin});
  }

  /// The record for [server], signed in for the app [clientId] with [accountToken]: [again]'s,
  /// signed in again, when given. Throws [NotThatMediaServer] when [again] is another server.
  MediaServerRecord record(
    PlexResource server, {
    required String accountToken,
    required String clientId,
    MediaServerRecord? again,
  }) {
    if (again != null &&
        (again.kind != MediaServerKind.plex ||
            again.serverId != server.serverId)) {
      throw const NotThatMediaServer();
    }
    if (server.addresses.isEmpty) {
      throw ArgumentError('A server with no address the app may use.');
    }
    return MediaServerRecord(
      id: again?.id ?? newMediaId(),
      kind: MediaServerKind.plex,
      name: server.name,
      serverId: server.serverId,
      addresses: server.addresses,
      deviceId: clientId,
      token: server.token,
      accountToken: accountToken,
    );
  }

  /// Ends the account sign-in [accountToken], which the app [clientId] got and no record kept.
  Future<void> signOut({
    required String accountToken,
    required String clientId,
  }) => _endAccountSignIn(
    _client,
    _app,
    accountToken: accountToken,
    clientId: clientId,
  );
}

/// Ends a Plex account's sign-in [accountToken], which the app [clientId] got, at plex.tv.
Future<void> _endAccountSignIn(
  http.Client client,
  MediaClient app, {
  required String accountToken,
  required String clientId,
}) async {
  final response = await MediaHttp(client, plexTv).send(
    'DELETE',
    '/api/v2/users/signout',
    headers: {..._json, ..._named(app, clientId), 'x-plex-token': accountToken},
  );
  // A sign-in plex.tv no longer takes has ended already.
  if (response.statusCode != 401) {
    checkMediaStatus(response);
  }
}

// Plex's names, from its own client profiles and answers, where FFmpeg's differ.
const _ffmpegNames = {
  'mpegts': 'ts',
  'matroska': 'mkv',
  '3gpp': '3gp',
  'srt': 'subrip',
  'tx3g': 'mov_text',
  'pgs': 'pgssub',
  'hdmv_pgs_subtitle': 'pgssub',
  'vobsub': 'dvdsub',
  'dvd_subtitle': 'dvdsub',
  'dvb_sub': 'dvbsub',
  'dvb_subtitle': 'dvbsub',
};

String? _ffmpegName(Object? plexName) => plexName is String
    ? _ffmpegNames[plexName.toLowerCase()] ?? plexName.toLowerCase()
    : null;

/// What Plex converts to, as `X-Plex-Client-Profile-Extra` writes it: H.264 in HLS's MPEG-TS, with
/// audio the player decodes; [maxBitrate] caps the video, in bits a second, and [maxWidth] its
/// picture, in pixels.
String plexProfileExtra({int? maxBitrate, int? maxWidth}) => [
  if (maxBitrate != null)
    'add-limitation(scope=videoCodec&scopeName=*&type=upperBound'
        '&name=video.bitrate&value=${math.max(1, maxBitrate ~/ 1000)}'
        '&replace=true)',
  if (maxWidth != null)
    'add-limitation(scope=videoCodec&scopeName=*&type=upperBound'
        '&name=video.width&value=$maxWidth&replace=true)',
  'add-transcode-target(type=videoProfile&context=streaming&protocol=hls'
      '&container=mpegts&videoCodec=h264&audioCodec=aac,ac3,eac3,mp3)',
].join('+');

/// A Plex Media Server, signed in as its record says.
class PlexServer implements MediaServer {
  PlexServer(
    this.record,
    this._client,
    this._app, {
    PlayerCapabilities? capabilities,
    this.probeTimeout = const Duration(seconds: 2),
  }) : capabilities = capabilities ?? capabilitiesFor(defaultTargetPlatform);

  final MediaServerRecord record;
  final PlayerCapabilities capabilities;

  /// How long an address may take to say which server answers there.
  final Duration probeTimeout;

  final http.Client _client;
  final MediaClient _app;

  /// The address in use, kept until a request there can't connect.
  MediaHttp? _chosen;
  Future<MediaHttp>? _choosing;

  static const _pageSize = 200;

  String get _token => record.token ?? (throw const MediaServerSignedOut());

  Map<String, String> get _signIn => {
    ..._named(_app, record.deviceId),
    'x-plex-token': _token,
  };

  Future<MediaHttp> _media() async =>
      _chosen ??
      await (_choosing ??= _choose().whenComplete(() => _choosing = null));

  /// The first of the record's addresses, in its order, where its server answers. All are asked at
  /// once and without the token, which goes only where the server's own id answers.
  Future<MediaHttp> _choose() async {
    final answers = await Future.wait(record.addresses.map(_isTheServer));
    for (final (index, address) in record.addresses.indexed) {
      if (answers[index]) {
        return _chosen = MediaHttp(_client, address);
      }
    }
    throw const ConnectionException('No address answered as the server');
  }

  Future<bool> _isTheServer(Uri address) async {
    try {
      final response = await MediaHttp(
        _client,
        address,
        timeout: probeTimeout,
      ).send('GET', '/identity', headers: _json);
      return response.statusCode == 200 &&
          switch (mediaJsonOrNull(response)) {
            {'MediaContainer': {'machineIdentifier': final String id}} =>
              id == record.serverId,
            _ => false,
          };
    } on ConnectionException {
      return false;
    } on FormatException {
      return false;
    }
  }

  /// Sends [method] to [path] on the address in use with the sign-in, and answers whatever the
  /// server answers.
  Future<http.Response> _request(
    String method,
    String path, {
    Map<String, String> query = const {},
    Map<String, String> headers = const {},
  }) async {
    final media = await _media();
    try {
      return await media.send(
        method,
        path,
        query: query,
        headers: {..._json, ..._signIn, ...headers},
      );
    } on ConnectionException {
      // Another of its addresses may answer the next request.
      if (identical(_chosen, media)) {
        _chosen = null;
      }
      rethrow;
    }
  }

  Future<Object?> _send(
    String method,
    String path, {
    Map<String, String> query = const {},
    Map<String, String> headers = const {},
  }) async {
    final response = await _request(
      method,
      path,
      query: query,
      headers: headers,
    );
    checkMediaStatus(response);
    return response.bodyBytes.isEmpty ? null : mediaJson(response);
  }

  Future<Object?> _get(
    String path, {
    Map<String, String> query = const {},
    Map<String, String> headers = const {},
  }) => _send('GET', path, query: query, headers: headers);

  @override
  bool get converts => true;

  @override
  bool get hasRatings => true;

  @override
  bool get hasScores => false;

  @override
  Future<List<MediaLibrary>> libraries() async => [
    for (final section in _listed(await _get('/library/sections'), 'Directory'))
      if (section case {
        'key': String id,
        'title': String name,
        'type': 'movie' || 'show',
      })
        MediaLibrary(
          id: id,
          name: name,
          kind: section['type'] == 'movie'
              ? MediaLibraryKind.movies
              : MediaLibraryKind.shows,
        ),
  ];

  @override
  Future<List<MediaItem>> items(
    MediaLibrary library, {
    MediaListing listing = const MediaListing(),
  }) async {
    final direction = listing.descending ? ':desc' : '';
    return [
      ...(await _paged(
        '/library/sections/${library.id}/all',
        query: {
          'type': library.kind == MediaLibraryKind.movies ? '1' : '2',
          // Ties fall back to the sort title, as Plex's own apps break them.
          'sort': switch (listing.order) {
            MediaOrder.name => 'titleSort$direction',
            MediaOrder.year => 'year$direction,titleSort',
            // It has no scores of its users', so their order is never offered.
            MediaOrder.added ||
            MediaOrder.myScore => 'addedAt$direction,titleSort',
            MediaOrder.rating => 'audienceRating$direction,titleSort',
            MediaOrder.latestEpisode => 'episode.addedAt$direction,titleSort',
          },
          'unwatched': ?switch (listing.watched) {
            WatchedFilter.all => null,
            WatchedFilter.unwatched => '1',
            WatchedFilter.watched => '0',
          },
          'genre': ?listing.genre?.id,
        },
      )).map(_item).nonNulls,
    ];
  }

  @override
  Future<List<MediaCollection>> collections(MediaLibrary library) async => [
    for (final json in await _paged(
      '/library/sections/${library.id}/collections',
    ))
      if (json case {
        'ratingKey': String id,
        'title': String title,
        'type': 'collection',
        // A collection of seasons or episodes is left out: its screen lists only movies and shows,
        // so its count would promise what it doesn't show.
        'subtype': 'movie' || 'show',
      })
        MediaCollection(
          id: id,
          title: title,
          count: _id(json['childCount']),
          image: _string(json['thumb']),
        ),
  ];

  @override
  Future<List<MediaItem>> collectionItems(MediaCollection collection) async => [
    for (final json in await _paged(
      '/library/collections/${collection.id}/children',
    ))
      if (_item(json) case final item?
          when item.kind == MediaItemKind.movie ||
              item.kind == MediaItemKind.show)
        item,
  ];

  /// Every entry of [path]'s answer, asked for a page at a time.
  Future<List<Map<String, Object?>>> _paged(
    String path, {
    Map<String, String> query = const {},
  }) async {
    final found = <Map<String, Object?>>[];
    for (var start = 0; ; start += _pageSize) {
      final answer = await _get(
        path,
        query: query,
        headers: {
          'x-plex-container-start': '$start',
          'x-plex-container-size': '$_pageSize',
        },
      );
      final page = _listed(answer, 'Metadata');
      found.addAll(page);
      final total = switch (answer) {
        {'MediaContainer': {'totalSize': int total}} => total,
        _ => 0,
      };
      if (page.isEmpty || start + page.length >= total) {
        return found;
      }
    }
  }

  @override
  Future<MediaFilterValues> filterValues(MediaLibrary library) async =>
      MediaFilterValues(
        genres: [
          for (final genre in _listed(
            await _get('/library/sections/${library.id}/genre'),
            'Directory',
          ))
            if (genre case {'key': String id, 'title': String name})
              MediaGenre(id: id, name: name),
        ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
      );

  @override
  Future<List<MediaItem>> seasons(MediaItem show) async => [
    // Without it, a show's seasons begin with one holding all its episodes.
    ..._listed(
      await _get(
        '/library/metadata/${show.id}/children',
        query: {'excludeAllLeaves': '1'},
      ),
      'Metadata',
    ).map(_item).nonNulls,
  ];

  @override
  Future<List<MediaItem>> episodes(MediaItem season) async => [
    ..._listed(
      await _get('/library/metadata/${season.id}/children'),
      'Metadata',
    ).map(_item).nonNulls,
  ];

  @override
  Future<List<MediaItem>> allEpisodes(MediaItem show) async => [
    ..._listed(
      await _get('/library/metadata/${show.id}/allLeaves'),
      'Metadata',
    ).map(_item).nonNulls,
  ];

  @override
  Future<MediaItem?> nextUp(MediaItem show) async {
    final json = _listed(
      await _get('/library/metadata/${show.id}', query: {'includeOnDeck': '1'}),
      'Metadata',
    ).firstOrNull;
    return switch (json?['OnDeck']) {
      {'Metadata': final Map<String, Object?> episode} => _item(episode),
      _ => null,
    };
  }

  @override
  Future<List<MediaItem>> continueWatching() async => [
    ..._listed(
      await _get(
        '/library/onDeck',
        headers: {
          'x-plex-container-start': '0',
          'x-plex-container-size': '$continueWatchingLimit',
        },
      ),
      'Metadata',
    ).map(_item).nonNulls,
  ];

  @override
  Future<void> setPlayed(MediaItem item, {required bool played}) => _send(
    'GET',
    played ? '/:/scrobble' : '/:/unscrobble',
    query: {'key': item.id, 'identifier': 'com.plexapp.plugins.library'},
  );

  @override
  Future<MediaDetails> details(MediaItem item) async {
    final json =
        _listed(
          await _get(
            '/library/metadata/${item.id}',
            query: {
              'includeMarkers': '1',
              'includeChapters': '1',
              'includeReviews': '1',
            },
          ),
          'Metadata',
        ).firstOrNull ??
        (throw const FormatException('Not an item'));
    final details = _item(json) ?? (throw const FormatException('Not a video'));
    return MediaDetails(
      item: details,
      summary: _text(json['summary']),
      tagline: _text(json['tagline']),
      genres: [for (final genre in _maps(json['Genre'])) ?_text(genre['tag'])],
      studios: [?_text(json['studio'])],
      contentRating: _text(json['contentRating']),
      ratings: _ratings(json),
      premiered: _day(json['originallyAvailableAt']),
      people: [
        for (final (list, kind) in const [
          ('Role', PersonKind.actor),
          ('Director', PersonKind.director),
          ('Writer', PersonKind.writer),
          ('Producer', PersonKind.producer),
        ])
          for (final person in _maps(json[list]))
            if (_text(person['tag']) case final name?)
              MediaPerson(
                name: name,
                kind: kind,
                role: _text(person['role']),
                // Often a picture on plex.tv's servers, which `image` has this server fetch.
                image: _string(person['thumb']),
              ),
      ],
      reviews: [
        for (final review in _maps(json['Review']))
          if ((_text(review['tag']), _text(review['text'])) case (
            final critic?,
            final text?,
          ))
            MediaReview(
              critic: critic,
              text: text,
              publication: _text(review['source']),
              fresh: switch (review['image']) {
                'rottentomatoes://image.review.fresh' => true,
                'rottentomatoes://image.review.rotten' => false,
                _ => null,
              },
              link: switch (Uri.tryParse(_string(review['link']) ?? '')) {
                final link?
                    when link.isScheme('https') && link.host.isNotEmpty =>
                  link,
                _ => null,
              },
            ),
      ],
      chapters: [
        for (final chapter in _maps(json['Chapter']))
          if (_id(chapter['startTimeOffset']) case final start?)
            MediaChapter(
              start: Duration(milliseconds: start),
              title: _text(chapter['tag']),
              image: _string(chapter['thumb']),
            ),
      ],
      file:
          details.kind == MediaItemKind.movie ||
              details.kind == MediaItemKind.episode
          ? _file(json)
          : null,
      segments: [
        for (final marker in _maps(json['Marker']))
          if (marker
              case {
                'type': 'intro' || 'credits',
                'startTimeOffset': int start,
                'endTimeOffset': int end,
              }
              when end > start)
            MediaSegment(
              marker['type'] == 'intro'
                  ? SegmentKind.intro
                  : SegmentKind.credits,
              Duration(milliseconds: start),
              Duration(milliseconds: end),
            ),
      ],
    );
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
    final json =
        _listed(
          await _get('/library/metadata/${item.id}'),
          'Metadata',
        ).firstOrNull ??
        (throw const FormatException('Not an item'));
    final versions = _maps(json['Media']);
    final mediaIndex = sourceId == null
        ? 0
        : versions.indexWhere((media) => '${media['id']}' == sourceId);
    if (mediaIndex < 0 || mediaIndex >= versions.length) {
      throw const FormatException('Not a version of the item');
    }
    final media = versions[mediaIndex];
    // A movie kept in several files plays its first: a session plays one file.
    final part =
        _maps(media['Part']).firstOrNull ??
        (throw const FormatException('A version without a file'));
    final streams = [
      for (final stream in _maps(part['Stream']))
        if (_id(stream['id']) != null) stream,
    ];
    final audio = streams.where((stream) => stream['streamType'] == 2);
    final subtitles = streams.where((stream) => stream['streamType'] == 3);
    final keptAudio =
        audio.where((stream) => stream['selected'] == true).firstOrNull ??
        audio.firstOrNull;
    final chosenAudio =
        audio.where((stream) => _id(stream['id']) == audioIndex).firstOrNull ??
        keptAudio;
    final asked = subtitles
        .where((stream) => _id(stream['id']) == subtitleIndex)
        .firstOrNull;

    final bitrate = _id(media['bitrate']);
    final fits =
        _plays(media, chosenAudio) &&
        (maxBitrate == null ||
            (bitrate != null && bitrate * 1000 <= maxBitrate));
    final direct = !convert && fits && (asked == null || _shownAsItIs(asked));
    // Plex tells only that it converts; the app knows why, as it judged what the player plays.
    final reasons = {
      if (convert) ConversionReason.device,
      if (maxBitrate != null &&
          (bitrate == null || bitrate * 1000 > maxBitrate))
        ConversionReason.quality,
      if (!capabilities.containers.contains(_ffmpegName(media['container'])))
        ConversionReason.container,
      if (!capabilities.videoCodecs.contains(_ffmpegName(media['videoCodec'])))
        ConversionReason.video,
      if (chosenAudio != null &&
          !capabilities.audioCodecs.contains(_ffmpegName(chosenAudio['codec'])))
        ConversionReason.audio,
      if (asked != null && !_shownAsItIs(asked)) ConversionReason.subtitle,
    };
    // The player loads a subtitle file itself; any other subtitle asked for in a conversion goes
    // into the picture.
    final burn = !direct && asked != null && !_isTextFile(asked) ? asked : null;
    // A conversion takes its audio and the subtitle it burns in from the selection Plex keeps for
    // the file; the query's choice doesn't count.
    if (!direct &&
        (chosenAudio != keptAudio ||
            burn != null && burn['selected'] != true)) {
      await _send(
        'PUT',
        '/library/parts/${part['id']}',
        query: {
          if (chosenAudio != null) 'audioStreamID': '${chosenAudio['id']}',
          if (burn != null) 'subtitleStreamID': '${burn['id']}',
          'allParts': '1',
        },
      );
    }
    final session = newMediaId();
    final query = {
      'path': '/library/metadata/${item.id}',
      'mediaIndex': '$mediaIndex',
      'partIndex': '0',
      'protocol': 'hls',
      // Plex plays any file as it is when asked to, so the app judges what the player plays.
      'directPlay': direct ? '1' : '0',
      // Without it, Plex may send the file's own video in another container.
      'directStream': convert ? '0' : '1',
      'directStreamAudio': '1',
      'subtitles': burn != null ? 'burn' : 'none',
      'session': session,
      'hasMDE': '1',
      // Plex turns down a platform it has no profile of its own for, such as macOS, without it.
      'X-Plex-Client-Profile-Name': 'Generic',
      'X-Plex-Client-Profile-Extra': plexProfileExtra(
        maxBitrate: direct
            ? null
            : convert
            ? math.min(maxBitrate ?? convertedBitrate, convertedBitrate)
            : maxBitrate,
        maxWidth: convert ? convertedWidth : null,
      ),
      ..._device(_app),
    };
    final headers = {'x-plex-session-identifier': session};
    final decision = await _get(
      '/video/:/transcode/universal/decision',
      query: query,
      headers: headers,
    );
    final container = switch (decision) {
      {'MediaContainer': final Map<String, Object?> container} => container,
      _ => throw const FormatException('Not a decision'),
    };
    // From 2000 on, Plex's codes are failures; direct play turned down by the app is not one.
    for (final step in ['general', 'transcode', 'mde']) {
      if (_id(container['${step}DecisionCode']) case final code?
          when code >= 2000) {
        throw MediaServerRefusedPlayback(
          _string(container['${step}DecisionText']),
        );
      }
    }
    final decided =
        _maps(
          _maps(_maps(container['Metadata']).firstOrNull?['Media'])
              .firstOrNull?['Part'],
        ).firstOrNull ??
        (throw const FormatException('A decision without a file'));
    final playsFile = decided['decision'] == 'directplay';
    if (convert && playsFile) {
      throw const MediaServerRefusedPlayback(null);
    }
    final path = playsFile
        ? _string(decided['key']) ??
              (throw const FormatException('A file without its address'))
        : Uri(
            path: '/video/:/transcode/universal/start.m3u8',
            queryParameters: query,
          ).toString();
    final converted = _maps(decided['Stream']);
    final convertedAudio = _id(
      converted.where((stream) => stream['streamType'] == 2).firstOrNull?['id'],
    );
    final burned = _id(
      converted
          .where(
            (stream) =>
                stream['streamType'] == 3 && stream['decision'] == 'burn',
          )
          .firstOrNull?['id'],
    );
    final audioTracks = _tracks(
      audio,
      playsFile: playsFile,
      converted: convertedAudio,
    );
    final subtitleTracks = _tracks(
      subtitles,
      playsFile: playsFile,
      converted: burned,
    );
    final shownSubtitle =
        asked ??
        subtitles.where((stream) => stream['selected'] == true).firstOrNull;
    return Playback(
      itemId: item.id,
      origin: (await _media()).origin,
      path: path,
      headers: {..._signIn, ...headers},
      transcoding: !playsFile,
      conversionReasons: playsFile ? const {} : reasons,
      sessionId: session,
      sourceId: '${media['id']}',
      length: switch (_id(media['duration'])) {
        final int ms when ms > 0 => Duration(milliseconds: ms),
        _ => item.length,
      },
      audio: audioTracks,
      subtitles: subtitleTracks,
      audioIndex: playsFile ? _id(chosenAudio?['id']) : convertedAudio,
      subtitleIndex: subtitleTracks
          .where(
            (track) =>
                track.index == _id(shownSubtitle?['id']) &&
                track.place is! NewSession,
          )
          .firstOrNull
          ?.index,
    );
  }

  /// Whether the player plays [media]'s file as it is, with [audio] its sound.
  bool _plays(Map<String, Object?> media, Map<String, Object?>? audio) =>
      capabilities.containers.contains(_ffmpegName(media['container'])) &&
      capabilities.videoCodecs.contains(_ffmpegName(media['videoCodec'])) &&
      (audio == null ||
          capabilities.audioCodecs.contains(_ffmpegName(audio['codec'])));

  /// Whether the player shows [subtitle] while it plays the file as it is: inside the file, or as a
  /// file of its own beside it.
  bool _shownAsItIs(Map<String, Object?> subtitle) => subtitle['key'] is String
      ? _isTextFile(subtitle)
      : _isShownInside(subtitle);

  /// Whether the player shows [subtitle] inside the file it plays.
  bool _isShownInside(Map<String, Object?> subtitle) =>
      capabilities.subtitlesInside.contains(_ffmpegName(subtitle['codec']));

  /// Whether [subtitle] is a file of its own beside the video that the player loads.
  bool _isTextFile(Map<String, Object?> subtitle) =>
      subtitle['key'] is String &&
      capabilities.subtitleFiles.contains(_ffmpegName(subtitle['codec']));

  /// [streams]' tracks and where the player finds each: in a file played as it is, the streams
  /// inside it count in the file's order, as libmpv counts them, beside the files Plex serves on
  /// their own; a conversion holds only the audio [converted], or the subtitle it burned in.
  List<PlaybackTrack> _tracks(
    Iterable<Map<String, Object?>> streams, {
    required bool playsFile,
    required int? converted,
  }) {
    final inFile =
        streams
            .where(
              (stream) =>
                  stream['key'] is! String && _id(stream['index']) != null,
            )
            .toList()
          ..sort((a, b) => _id(a['index'])!.compareTo(_id(b['index'])!));
    final tracks = <PlaybackTrack>[];
    for (final (order, stream) in inFile.indexed) {
      final id = _id(stream['id'])!;
      final isAudio = stream['streamType'] == 2;
      final TrackPlace place;
      if (playsFile && (isAudio || _isShownInside(stream))) {
        place = InStream(order + 1);
      } else if (id == converted) {
        place = isAudio ? const InStream(1) : const InPicture();
      } else {
        place = const NewSession();
      }
      tracks.add(_track(stream, place));
    }
    for (final stream in streams.where((stream) => stream['key'] is String)) {
      tracks.add(
        _track(
          stream,
          _isTextFile(stream)
              ? SubtitleFile(stream['key']! as String)
              : _id(stream['id']) == converted
              ? const InPicture()
              : const NewSession(),
        ),
      );
    }
    return tracks;
  }

  PlaybackTrack _track(Map<String, Object?> stream, TrackPlace place) =>
      PlaybackTrack(
        index: _id(stream['id'])!,
        title:
            _string(stream['extendedDisplayTitle']) ??
            _string(stream['displayTitle']) ??
            '${stream['id']}',
        language: _language(stream),
        place: place,
        name: _string(stream['title']),
        codec: _string(stream['codec']),
        channels: _id(stream['channels']),
        isDefault: stream['default'] == true,
        forced: stream['forced'] == true,
        hearingImpaired: stream['hearingImpaired'] == true,
        // Plex gives a subtitle beside the video an address of its own.
        isExternal: stream['key'] is String,
      );

  @override
  Future<void> report(
    Playback playback,
    PlaybackEvent event,
    Duration position,
  ) async {
    final answer = await _send(
      'POST',
      '/:/timeline',
      query: {
        'ratingKey': playback.itemId,
        'key': '/library/metadata/${playback.itemId}',
        'state': switch (event) {
          PlaybackEvent.started || PlaybackEvent.progress => 'playing',
          PlaybackEvent.paused => 'paused',
          PlaybackEvent.stopped => 'stopped',
        },
        'time': '${position.inMilliseconds}',
        if (playback.length case final length?)
          'duration': '${length.inMilliseconds}',
        ..._device(_app),
      },
      headers: {'x-plex-session-identifier': playback.sessionId},
    );
    // The server's owner ended the session, or the server won't let it go on.
    if (answer case {'MediaContainer': final Map<String, Object?> container}
        when container['terminationCode'] is int) {
      throw MediaServerRefusedPlayback(_string(container['terminationText']));
    }
  }

  @override
  Future<void> stopTranscode(Playback playback) async {
    if (!playback.transcoding) {
      return;
    }
    final response = await _request(
      'GET',
      '/video/:/transcode/universal/stop',
      query: {'session': playback.sessionId},
    );
    // A conversion that ended already isn't there to stop.
    if (response.statusCode != 404) {
      checkMediaStatus(response);
    }
  }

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
    final response = await _request(
      'GET',
      '/photo/:/transcode',
      query: {
        'url': path,
        'width': '$width',
        // Tall enough that only the width limits the picture, whatever its shape.
        'height': '${width * 4}',
        'upscale': '0',
      },
      headers: {'accept': 'image/*'},
    );
    checkMediaStatus(response);
    if (!(response.headers['content-type'] ?? '').startsWith('image/')) {
      throw const FormatException('Not a picture');
    }
    return response.bodyBytes;
  }

  /// Ends the account's sign-in on this device at plex.tv, which ends it for each server the
  /// account added here.
  @override
  Future<void> signOut() async {
    if (record.accountToken case final accountToken?) {
      await _endAccountSignIn(
        _client,
        _app,
        accountToken: accountToken,
        clientId: record.deviceId,
      );
    }
  }

  /// An item from a list, or null for a kind of item the app doesn't show.
  MediaItem? _item(Map<String, Object?> json) {
    if (json case {
      'ratingKey': String id,
      'title': String title,
      'type': String type,
    }) {
      final kind = switch (type) {
        'movie' => MediaItemKind.movie,
        'show' => MediaItemKind.show,
        'season' => MediaItemKind.season,
        'episode' => MediaItemKind.episode,
        _ => null,
      };
      if (kind == null) {
        return null;
      }
      final isGroup =
          kind == MediaItemKind.show || kind == MediaItemKind.season;
      final episodes = _id(json['leafCount']);
      final watched = _id(json['viewedLeafCount']);
      final offset = _id(json['viewOffset']);
      return MediaItem(
        id: id,
        kind: kind,
        title: title,
        sortTitle: _string(json['titleSort']),
        year: _id(json['year']),
        number: kind == MediaItemKind.season || kind == MediaItemKind.episode
            ? _id(json['index'])
            : null,
        season: kind == MediaItemKind.episode ? _id(json['parentIndex']) : null,
        showId: switch (kind) {
          MediaItemKind.season => _string(json['parentRatingKey']),
          MediaItemKind.episode => _string(json['grandparentRatingKey']),
          _ => null,
        },
        showTitle: switch (kind) {
          MediaItemKind.season => _string(json['parentTitle']),
          MediaItemKind.episode => _string(json['grandparentTitle']),
          _ => null,
        },
        length: switch (_id(json['duration'])) {
          final int ms when ms > 0 && !isGroup => Duration(milliseconds: ms),
          _ => null,
        },
        position: offset != null && offset > 0
            ? Duration(milliseconds: offset)
            : null,
        played: isGroup
            ? episodes != null && episodes > 0 && watched == episodes
            : (_id(json['viewCount']) ?? 0) > 0,
        episodes: isGroup && episodes != null && episodes > 0 ? episodes : null,
        watched: isGroup && episodes != null && episodes > 0
            ? (watched ?? 0).clamp(0, episodes)
            : null,
        image: _string(json['thumb']),
        backdrop: _string(json['art']),
      );
    }
    return null;
  }
}

/// The [name] entries of a Plex answer's `MediaContainer`; none when it has none.
List<Map<String, Object?>> _listed(Object? answer, String name) =>
    switch (answer) {
      {'MediaContainer': final Map<String, Object?> container} => _maps(
        container[name],
      ),
      _ => throw const FormatException('Not a Plex answer'),
    };

/// An item's ratings from its `Rating` list, each with its source; an answer without one has its
/// critics' `rating` and its `audienceRating`.
List<MediaRating> _ratings(Map<String, Object?> json) {
  final listed = _maps(json['Rating']);
  final entries = listed.isNotEmpty
      ? [
          for (final rating in listed)
            (rating['type'], rating['value'], rating['image']),
        ]
      : [
          ('critic', json['rating'], json['ratingImage']),
          ('audience', json['audienceRating'], json['audienceRatingImage']),
        ];
  return [
    for (final (type, value, image) in entries)
      if ((type, value) case ('critic' || 'audience', final num score))
        MediaRating(
          kind: type == 'critic' ? RatingKind.critic : RatingKind.audience,
          score: score.toDouble(),
          source: switch (image) {
            final String image when image.startsWith('rottentomatoes://') =>
              RatingSource.rottenTomatoes,
            final String image when image.startsWith('imdb://') =>
              RatingSource.imdb,
            final String image when image.startsWith('themoviedb://') =>
              RatingSource.tmdb,
            _ => null,
          },
        ),
  ];
}

/// The file of an item's first version, the one Plex plays unless asked for another.
MediaFile? _file(Map<String, Object?> json) {
  final media = _maps(json['Media']).firstOrNull;
  if (media == null) {
    return null;
  }
  final streams = _maps(_maps(media['Part']).firstOrNull?['Stream']);
  final video = streams
      .where((stream) => stream['streamType'] == 1)
      .firstOrNull;
  final audio = streams.where((stream) => stream['streamType'] == 2).toList();
  // The version's own audio fields describe its best track; the one it plays is selected.
  final played =
      audio.where((stream) => stream['selected'] == true).firstOrNull ??
      audio.where((stream) => stream['default'] == true).firstOrNull ??
      audio.firstOrNull;
  return MediaFile(
    container: _text(media['container']),
    videoCodec: _text(media['videoCodec']),
    width: _id(media['width']),
    height: _id(media['height']),
    hdr: video == null ? null : _hdr(video),
    bitrate: switch (_id(media['bitrate'])) {
      final kilobits? => kilobits * 1000,
      null => null,
    },
    audioCodec: _text(played?['codec']),
    channels: _id(played?['channels']),
    audioLanguages: {
      for (final stream in audio)
        if (_language(stream) case final language? when language != 'und')
          language,
    }.toList(),
  );
}

/// The name Plex's own apps give a video's high dynamic range: Dolby Vision where the stream
/// carries it, else by the picture's transfer.
String? _hdr(Map<String, Object?> video) => switch (video) {
  {'DOVIPresent': true} => 'Dolby Vision',
  {'colorTrc': 'smpte2084'} => 'HDR10',
  {'colorTrc': 'arib-std-b67'} => 'HLG',
  _ => null,
};

String? _language(Map<String, Object?> stream) =>
    _string(stream['languageTag']) ?? _string(stream['languageCode']);

/// A text Plex sent, trimmed; null when it sent none or only spaces.
String? _text(Object? value) => switch (value) {
  final String text when text.trim().isNotEmpty => text.trim(),
  _ => null,
};

/// A day Plex writes as `1968-10-04`, at midnight UTC.
DateTime? _day(Object? value) => switch (value) {
  // A date without a time is read as the device's midnight: its fields are the day's own.
  final String text => switch (DateTime.tryParse(text)) {
    final date? => DateTime.utc(date.year, date.month, date.day),
    null => null,
  },
  _ => null,
};

List<Map<String, Object?>> _maps(Object? list) => [
  if (list is List<Object?>)
    for (final item in list)
      if (item is Map<String, Object?>) item,
];

/// A number Plex writes either as one or as text: its decisions name ids in text.
int? _id(Object? value) => switch (value) {
  final int number => number,
  final String text => int.tryParse(text),
  _ => null,
};

String? _string(Object? value) =>
    value is String && value.isNotEmpty ? value : null;
