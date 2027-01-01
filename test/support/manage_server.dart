import 'dart:convert';

import 'package:http/http.dart' as http;

import 'fake_server.dart';
import 'images.dart';
import 'screens.dart';

/// Stands in for a server an admin manages: it answers the account as an admin's, and the
/// library, series and folder calls from its own lists, which those calls change as the server
/// would.
/// A series' own answer is its row, its fields set by hand under `hand_edited` when a test gives
/// them, with its own `is_sensitive` — false unless the row sets it — and `library_sensitive`, true
/// when a library holding it is; unless [knowsSensitive] is false, as on a server from before the
/// flag, which sends neither, nor a library's `is_sensitive`. A series' books come from [books],
/// and a book's own answer from its row there; a change to a book changes its row as the server
/// would. The covers it has are the paths in [covers]; choosing or resetting a cover only answers
/// 204. The online sources are [providers]; a series may be looked up through [seriesProviders],
/// the first its own. A search finds what [candidates] holds for `source:query`, else for its query
/// alone, and matching a series to an entry only answers 204. The contact is [appContact], else
/// [serverContact]; unless [knowsContact] is false, as on a server from before it, whose contact
/// calls answer 404. The mail settings in effect are [appEmail], else [serverEmail], and
/// [emailUnreadable] says whether settings set in the app no longer open; a test mail goes out.
/// Unless [knowsEmail] is false, as on a server from before they could be set in the app, whose
/// email calls answer 404.
/// The accounts are [users], the signed-in one being id 1 — alice, an admin, unless [users] says
/// otherwise; a change to an account changes its row as the server would, refusing to make the
/// last enabled admin a member and the actions on your own account; a reset code is
/// [resetCode]. Which libraries each account sees is [libraryAccess], all of them unless it says
/// otherwise; naming a library there isn't is refused. The open invites are [invites], newest first; a new one answers [newInviteCode]
/// and joins them as alice's, and withdrawing one they lack is refused with `invite_not_found`.
/// Whether anyone may sign up without one is [signUpOpen]. The modules compiled in are [modules],
/// each switched as it says; switching one changes it, and one not compiled in answers 404. The
/// scan status is [scanStatus];
/// asking for a scan while one runs or waits is refused, else it waits, as the server's would.
/// Music's bulk pass over the albums stands as [albumPass]; starting one while one runs, or
/// without a contact, is refused, else it runs. Video's pass stands as [videoPass], and is refused
/// without TMDB's key. An online source is listed while its module is on.
class ManageServer {
  ManageServer({
    List<Map<String, Object?>> libraries = const [],
    List<Map<String, Object?>> series = const [],
    List<Map<String, Object?>> directories = const [],
    Map<int, List<Map<String, Object?>>> books = const {},
    this.covers = const {},
    this.candidates = const {},
    List<Map<String, Object?>> providers = defaultProviders,
    this.seriesProviders = const ['anilist'],
    this.serverContact,
    this.appContact,
    this.knowsContact = true,
    this.serverEmail,
    this.appEmail,
    this.emailUnreadable = false,
    this.knowsEmail = true,
    this.knowsSensitive = true,
    List<Map<String, Object?>> users = const [yourAccount],
    List<Map<String, Object?>> invites = const [],
    this.signUpOpen = false,
    Map<int, Map<String, Object?>> libraryAccess = const {},
    Map<String, bool> modules = const {
      'books': true,
      'music': true,
      'video': true,
    },
    Map<String, Object?>? scanStatus,
    Map<String, Object?>? albumPass,
    Map<String, Object?>? videoPass,
    List<Map<String, Object?>> unmatchedVideos = const [],
    this.videoCandidates = const [],
    Map<String, Object?>? conversionSettings,
    List<Map<String, Object?>> conversions = const [],
  }) : scanStatus = scanStatus ?? scanStatusJson(),
       albumPass = albumPass ?? const {'current': null, 'last': null},
       videoPass = videoPass ?? const {'current': null, 'last': null},
       unmatchedVideos = [...unmatchedVideos],
       conversions = [...conversions],
       conversionSettings = {
         'pictures': 'hd',
         'at_once': 2,
         'encoder': 'video_toolbox',
         'converts_hdr': true,
         ...?conversionSettings,
       },
       modules = {...modules},
       libraryAccess = {...libraryAccess},
       users = [
         for (final one in users) {...one},
       ],
       invites = [
         for (final one in invites) {...one},
       ],
       providers = [
         for (final one in providers) {...one},
       ],
       libraries = [
         for (final one in libraries) {...one},
       ],
       directories = [
         for (final one in directories) {...one},
       ],
       books = {
         for (final MapEntry(key: seriesId, value: list) in books.entries)
           seriesId: [
             for (final one in list) {...one},
           ],
       },
       series = [
         for (final one in series)
           {
             ...one,
             'library_ids': [...one['library_ids']! as List<Object?>],
           },
       ];

  /// The libraries as `GET /api/v1/libraries` sends them, but without their `series_count`,
  /// which is counted from [series].
  final List<Map<String, Object?>> libraries;

  /// The series as `GET /api/v1/series` sends them.
  final List<Map<String, Object?>> series;

  /// The folders as `GET /api/v1/directories` sends them.
  final List<Map<String, Object?>> directories;

  /// Each series' books by its id, as `GET /api/v1/series/{id}/books` sends them.
  final Map<int, List<Map<String, Object?>>> books;

  /// The cover paths that answer a picture, such as `/api/v1/covers/book/7`; any other is a 404.
  final Set<String> covers;

  /// The entries an online source finds, by the query, as
  /// `GET /api/v1/series/{id}/metadata/candidates` sends them; any other query finds none.
  final Map<String, List<Map<String, Object?>>> candidates;

  /// The online sources as `GET /api/v1/metadata/providers` sends them; setting or removing a key
  /// changes its source's `key_set`.
  final List<Map<String, Object?>> providers;

  /// The sources a series may be looked up through, its own first.
  final List<String> seriesProviders;

  /// The contact the server was started with.
  final String? serverContact;

  /// The contact set in the app; setting or removing it changes this.
  String? appContact;

  /// Whether it knows `/api/v1/metadata/contact`.
  final bool knowsContact;

  /// The mail settings the server was started with, as `GET /api/v1/email/settings` shows them:
  /// `host`, `port`, `tls`, `username`, `password_set`, `from_address` and `from_name`.
  final Map<String, Object?>? serverEmail;

  /// The mail settings set in the app, as [serverEmail] holds them; setting or removing them
  /// changes this.
  Map<String, Object?>? appEmail;

  /// Whether settings set in the app are kept but no longer open; setting or removing them ends
  /// it.
  bool emailUnreadable;

  /// Whether it knows `/api/v1/email/settings` and `/api/v1/email/test_mails`.
  final bool knowsEmail;

  /// Whether it knows the sensitive flag of libraries and series.
  final bool knowsSensitive;

  /// The accounts as `GET /api/v1/users` sends them.
  final List<Map<String, Object?>> users;

  /// Each account's access by its id, as `GET /api/v1/users/{id}/library_access` sends it.
  final Map<int, Map<String, Object?>> libraryAccess;

  /// What `POST /api/v1/users/{id}/password_reset_code` answers.
  Map<String, Object?> resetCode = {
    'code': 'K7M2QX9P',
    'expires_at': unixSeconds(DateTime(2026, 12, 11, 14, 30)),
  };

  /// The invites as `GET /api/v1/invites` sends them.
  final List<Map<String, Object?>> invites;

  /// The code `POST /api/v1/invites` answers.
  String newInviteCode = 'ABCDEFGHJKMNPQRS';

  /// Whether anyone may sign up without an invite; setting it changes this.
  bool signUpOpen;

  /// Each module compiled in, in the server's order, and whether it is on.
  final Map<String, bool> modules;

  var _nextInviteId = 300;

  /// What `GET /api/v1/scan/status` answers; a test changes it as a scan moves on.
  Map<String, Object?> scanStatus;

  /// What `GET /api/v1/music/metadata/scan/status` answers; a test changes it as a pass moves on.
  Map<String, Object?> albumPass;

  /// What `GET /api/v1/video/metadata/scan/status` answers, as [albumPass].
  Map<String, Object?> videoPass;

  /// The titles without an entry of TMDB, as `GET /api/v1/video/metadata/unmatched` sends them;
  /// choosing an entry for one takes it out.
  final List<Map<String, Object?>> unmatchedVideos;

  /// How movies and shows are converted, and what runs, as `GET /api/v1/video/conversions` sends
  /// it; ending one takes it out.
  final Map<String, Object?> conversionSettings;
  final List<Map<String, Object?>> conversions;

  /// The error key a change of [conversionSettings] is refused with, while set.
  String? conversionRefusal;

  /// What TMDB finds for any of them.
  final List<Map<String, Object?>> videoCandidates;

  /// The language of the movies' and shows' details; setting another changes it.
  var videoLanguage = 'en';

  /// Whether the admin switched TVmaze on.
  var asksTvMaze = false;

  /// Why other settings for the details of videos are refused; null while they aren't.
  String? videoSettingsRefusal;

  /// Answers a request before the lists do, when it gives an answer: a refusal, say.
  http.Response? Function(http.Request request)? refuse;

  /// Holds a request until the future it gives completes, before anything answers it.
  Future<void>? Function(http.Request request)? hold;

  var _nextLibraryId = 100;
  var _nextDirectoryId = 200;

  late final FakeServer fake = bookServer(_answer);

  /// The requests that changed something, as `METHOD /path` with their JSON body if any.
  List<String> get changes => [
    for (final request in fake.requests)
      if (request.method != 'GET')
        '${request.method} ${request.url.path}'
            '${request.body.isEmpty ? '' : ' ${request.body}'}',
  ];

  Future<http.Response> _answer(http.Request request) async {
    if (hold?.call(request) case final held?) {
      await held;
    }
    if (refuse?.call(request) case final refusal?) {
      return refusal;
    }
    final segments = request.url.pathSegments.skip(2).toList();
    final body = request.body.isEmpty
        ? const <String, Object?>{}
        : jsonDecode(request.body) as Map<String, Object?>;
    return switch ((request.method, segments)) {
      ('GET', ['account']) => jsonAnswer(_user('1') ?? yourAccount),
      ('GET', ['users']) => jsonAnswer(users),
      ('PATCH', ['users', final id]) => _changeUser(id, body),
      ('PUT', ['users', final id, 'disabled']) => _onOther(id, (user) {
        user['disabled'] = true;
        return jsonAnswer(user);
      }),
      ('DELETE', ['users', final id, 'disabled']) => _onOther(id, (user) {
        user['disabled'] = false;
        return jsonAnswer(user);
      }),
      ('DELETE', ['users', final id]) => _onOther(id, (user) {
        users.remove(user);
        return http.Response('', 204);
      }),
      ('POST', ['users', final id, 'password_reset_code']) => _onOther(
        id,
        (_) => jsonAnswer(resetCode),
      ),
      ('DELETE', ['users', final id, 'two_factor']) => _onOther(id, (user) {
        user['two_factor'] = false;
        return jsonAnswer(user);
      }),
      ('GET', ['users', final id, 'library_access']) => switch (_user(id)) {
        null => notFound(),
        final user => jsonAnswer(
          libraryAccess[user['id']] ??
              {'all': true, 'library_ids': const <int>[]},
        ),
      },
      ('PUT', ['users', final id, 'library_access']) => _setAccess(id, body),
      ('GET', ['invites']) => jsonAnswer(invites),
      ('POST', ['invites']) => _createInvite(),
      ('DELETE', ['invites', final id]) => _withdrawInvite(id),
      ('GET', ['settings', 'sign_up']) => jsonAnswer({'open': signUpOpen}),
      ('PUT', ['settings', 'sign_up']) => switch (body) {
        {'open': final bool open} when body.length == 1 => jsonAnswer({
          'open': signUpOpen = open,
        }),
        _ => jsonAnswer({'error': 'invalid_request'}, 400),
      },
      ('GET', ['modules']) => jsonAnswer([
        for (final MapEntry(key: name, value: enabled) in modules.entries)
          {'name': name, 'enabled': enabled},
      ]),
      ('PATCH', ['modules', final name]) => switch (body) {
        _ when !modules.containsKey(name) => notFound(),
        {'enabled': final bool enabled} when body.length == 1 => jsonAnswer({
          'name': name,
          'enabled': modules[name] = enabled,
        }),
        _ => jsonAnswer({'error': 'invalid_request'}, 400),
      },
      ('GET', ['scan', 'status']) => jsonAnswer(scanStatus),
      ('POST', ['scan']) => _requestScan('all'),
      ('POST', ['directories', final id, 'scan']) => switch (directories
          .where((one) => '${one['id']}' == id)
          .firstOrNull) {
        {'scanned': false} => jsonAnswer({
          'error': 'directory_not_scanned',
        }, 409),
        final folder? => _requestScan({
          'folders': [folder['path']],
        }),
        null => notFound(),
      },
      ('GET', ['libraries']) => jsonAnswer([
        for (final library in libraries) _counted(library),
      ]),
      ('POST', ['libraries']) => _create(body),
      ('PATCH', ['libraries', final id]) => _change(
        _library(id),
        body,
        counted: true,
      ),
      ('DELETE', ['libraries', final id]) => _deleteLibrary(id),
      ('PUT', ['libraries', final id, 'series', final seriesId]) => _link(
        id,
        seriesId,
        add: true,
      ),
      ('DELETE', ['libraries', final id, 'series', final seriesId]) => _link(
        id,
        seriesId,
        add: false,
      ),
      ('GET', ['libraries', final id, 'series']) => jsonAnswer([
        for (final one in series)
          if ((one['library_ids']! as List<Object?>).contains(int.parse(id)))
            one,
      ]),
      ('GET', ['series']) => jsonAnswer(series),
      ('GET', ['series', final id]) => switch (_series(id)) {
        final one? => jsonAnswer(_own(one)),
        null => notFound(),
      },
      ('GET', ['books', final id]) => switch (_book(id)) {
        (final seriesId, final book) => jsonAnswer(_details(seriesId, book)),
        null => notFound(),
      },
      ('PATCH', ['books', final id]) => _changeBook(id, body),
      ('PATCH', ['series', final id]) => _change(_series(id), body),
      ('DELETE', ['series', final id]) => _deleteSeries(id),
      ('POST', ['series', final id, 'merges']) => _mergeSeries(id, body),
      ('GET', ['series', final id, 'books']) => jsonAnswer(
        books[int.parse(id)] ?? const [],
      ),
      ('GET', ['series', _, 'checkpoints']) => jsonAnswer([]),
      ('GET', ['series', final id, 'metadata', 'candidates']) => _found(
        id,
        request.url.queryParameters['query'],
        request.url.queryParameters['provider'],
      ),
      ('GET', ['metadata', 'providers']) => jsonAnswer([
        for (final one in providers)
          if (modules[const {'tmdb', 'tvmaze'}.contains(one['name'])
                  ? 'video'
                  : 'books'] ==
              true)
            one,
      ]),
      ('GET', ['video', 'conversion_settings']) => jsonAnswer(
        conversionSettings,
      ),
      ('PUT', ['video', 'conversion_settings']) => switch (conversionRefusal) {
        final key? => jsonAnswer({'error': key}, 400),
        null => jsonAnswer(conversionSettings..addAll(body)),
      },
      ('GET', ['video', 'conversions']) => jsonAnswer(conversions),
      ('DELETE', ['video', 'conversions', final id]) => () {
        conversions.removeWhere((one) => one['id'] == id);
        return http.Response('', 204);
      }(),
      ('GET', ['video', 'metadata', 'scan', 'status']) => jsonAnswer(videoPass),
      ('POST', ['video', 'metadata', 'scan']) => _startVideoPass(),
      ('GET', ['video', 'metadata', 'settings']) => jsonAnswer(
        _videoSettings(),
      ),
      ('PUT', ['video', 'metadata', 'settings']) => () {
        if (videoSettingsRefusal case final key?) {
          return jsonAnswer({'error': key}, 500);
        }
        videoLanguage = body['language']! as String;
        asksTvMaze = body['tvmaze'] as bool? ?? asksTvMaze;
        return jsonAnswer(_videoSettings());
      }(),
      ('GET', ['video', 'metadata', 'unmatched']) => jsonAnswer(
        unmatchedVideos,
      ),
      ('GET', ['video', _, _, 'metadata', 'candidates']) => jsonAnswer({
        'query': request.url.queryParameters['query'] ?? 'its own title',
        'candidates': videoCandidates,
      }),
      ('PUT', ['video', final kind, final id, 'metadata_source']) => () {
        unmatchedVideos.removeWhere(
          (one) => '${one['kind']}s' == kind && '${one['id']}' == id,
        );
        return jsonAnswer(const <String, Object?>{});
      }(),
      ('GET', ['music', 'metadata', 'scan', 'status']) => jsonAnswer(albumPass),
      ('POST', ['music', 'metadata', 'scan']) => _startAlbumPass(),
      ('PUT', ['metadata', 'providers', final name, 'key']) => _setKey(
        name,
        body['key'],
      ),
      ('DELETE', ['metadata', 'providers', final name, 'key']) => _removeKey(
        name,
      ),
      ('GET', ['metadata', 'contact']) when knowsContact => jsonAnswer({
        'contact': appContact ?? serverContact,
        'from': appContact != null
            ? 'app'
            : serverContact != null
            ? 'server'
            : null,
      }),
      ('PUT', ['metadata', 'contact']) when knowsContact => _setContact(
        body['contact'],
      ),
      ('DELETE', ['metadata', 'contact']) when knowsContact => _removeContact(),
      ('GET', ['email', 'settings']) when knowsEmail => jsonAnswer(
        _emailShown(),
      ),
      ('PUT', ['email', 'settings']) when knowsEmail => _setEmail(body),
      ('DELETE', ['email', 'settings']) when knowsEmail => _removeEmail(),
      ('POST', ['email', 'test_mails']) when knowsEmail =>
        appEmail == null && serverEmail == null
            ? jsonAnswer({'error': 'email_not_configured'}, 503)
            : http.Response('', 204),
      ('PUT', ['series', final id, 'metadata_source']) =>
        _series(id) == null ? notFound() : http.Response('', 204),
      ('POST', ['libraries', final id, 'metadata', final pass])
          when pass == 'scan' || pass == 'rematch' =>
        _library(id) == null
            ? notFound()
            : jsonAnswer({
                'current': {
                  'scope': {'library': int.parse(id)},
                  'mode': pass == 'scan' ? 'fill_gaps' : 'rematch',
                  'started_at': 1800000000,
                  'series': 0,
                  'matched': 0,
                  'unmatched': 0,
                  'sensitive': 0,
                  'no_provider': 0,
                  'key_missing': 0,
                  'failed': 0,
                },
                'last': null,
              }, 202),
      ('GET', ['directories']) => jsonAnswer(directories),
      ('POST', ['directories']) => _addDirectory(body),
      ('DELETE', ['directories', final id]) => _removeDirectory(id),
      ('PUT' || 'DELETE', ['series' || 'libraries', _, 'cover']) =>
        http.Response('', 204),
      ('GET', ['covers', _, _]) when covers.contains(request.url.path) =>
        http.Response.bytes(
          onePixelPng,
          200,
          headers: {'content-type': 'image/png'},
        ),
      _ => notFound(),
    };
  }

  Map<String, Object?> _counted(Map<String, Object?> library) => {
    for (final MapEntry(:key, :value) in library.entries)
      if (knowsSensitive || key != 'is_sensitive') key: value,
    // As the server: books adds its fields to every library but music's.
    if (library['library_type'] != 'music')
      'series_count': series
          .where(
            (one) =>
                (one['library_ids']! as List<Object?>).contains(library['id']),
          )
          .length,
  };

  Map<String, Object?>? _user(String id) =>
      users.where((one) => '${one['id']}' == id).firstOrNull;

  http.Response _changeUser(String id, Map<String, Object?> body) {
    final user = _user(id);
    if (user == null) {
      return notFound();
    }
    switch (body) {
      case {'role': final String role} when body.length == 1:
        final admins = users
            .where((one) => one['role'] == 'admin' && one['disabled'] != true)
            .length;
        if (user['role'] == 'admin' &&
            user['disabled'] != true &&
            role != 'admin' &&
            admins == 1) {
          return jsonAnswer({'error': 'last_admin'}, 409);
        }
        user['role'] = role;
      case {'email_verified': true} when body.length == 1:
        user['email_verified'] = true;
      default:
        return jsonAnswer({'error': 'invalid_request'}, 400);
    }
    return jsonAnswer(user);
  }

  http.Response _setAccess(String id, Map<String, Object?> body) {
    final user = _user(id);
    if (user == null) {
      return notFound();
    }
    final ids = body['library_ids']! as List<Object?>;
    if (ids.any((id) => _library('$id') == null)) {
      return jsonAnswer({'error': 'invalid_request'}, 400);
    }
    return jsonAnswer(libraryAccess[user['id']! as int] = body);
  }

  /// What [answer] makes of the account [id], unless it is unknown or your own.
  http.Response _onOther(
    String id,
    http.Response Function(Map<String, Object?> user) answer,
  ) => switch (_user(id)) {
    null => notFound(),
    _ when id == '1' => jsonAnswer({'error': 'own_account'}, 409),
    final user => answer(user),
  };

  http.Response _createInvite() {
    final invite = inviteJson(
      _nextInviteId++,
      created: DateTime(2026, 12, 11, 9),
    );
    invites.insert(0, invite);
    return jsonAnswer({
      'id': invite['id'],
      'code': newInviteCode,
      'expires_at': invite['expires_at'],
    }, 201);
  }

  http.Response _withdrawInvite(String id) {
    final before = invites.length;
    invites.removeWhere((one) => '${one['id']}' == id);
    return invites.length < before
        ? http.Response('', 204)
        : jsonAnswer({'error': 'invite_not_found'}, 404);
  }

  http.Response _startAlbumPass() {
    if (albumPass['current'] != null) {
      return jsonAnswer({'error': 'metadata_scan_in_progress'}, 409);
    }
    if (appContact == null && serverContact == null) {
      return jsonAnswer({'error': 'metadata_contact_missing'}, 409);
    }
    albumPass = {
      ...albumPass,
      'current': {
        'scope': 'all',
        'started_at': 1_766_400_000,
        ...albumPassProgressJson(albums: 3),
      },
    };
    return jsonAnswer(albumPass, 202);
  }

  Map<String, Object?> _videoSettings() => {
    'language': videoLanguage,
    'tvmaze': asksTvMaze,
    'shows_from': [
      if (_keyed('tmdb')?['key_set'] == true) 'tmdb',
      if (asksTvMaze) 'tvmaze',
    ],
  };

  http.Response _startVideoPass() {
    if ((_videoSettings()['shows_from']! as List<Object?>).isEmpty) {
      return jsonAnswer({'error': 'provider_key_missing'}, 409);
    }
    if (videoPass['current'] != null) {
      return jsonAnswer({'error': 'metadata_scan_in_progress'}, 409);
    }
    videoPass = {
      ...videoPass,
      'current': {
        'started_at': 1_766_400_000,
        'titles': 3,
        'matched': 0,
        'unmatched': 0,
        'failed': 0,
      },
    };
    return jsonAnswer(videoPass, 202);
  }

  http.Response _requestScan(Object scope) {
    if (scanStatus['current'] != null || scanStatus['pending'] != null) {
      return jsonAnswer({'error': 'scan_in_progress'}, 409);
    }
    scanStatus = {...scanStatus, 'pending': pendingScanJson(scope: scope)};
    return jsonAnswer(scanStatus, 202);
  }

  Map<String, Object?>? _library(String id) =>
      libraries.where((one) => '${one['id']}' == id).firstOrNull;

  /// The series [one] as its own answer has it.
  Map<String, Object?> _own(Map<String, Object?> one) => {
    ...one,
    if (knowsSensitive) ...{
      'is_sensitive': one['is_sensitive'] ?? false,
      'library_sensitive': libraries.any(
        (library) =>
            library['is_sensitive'] == true &&
            (one['library_ids']! as List<Object?>).contains(library['id']),
      ),
    },
  };

  Map<String, Object?>? _series(String id) =>
      series.where((one) => '${one['id']}' == id).firstOrNull;

  /// The book [id] and the series that holds it.
  (int, Map<String, Object?>)? _book(String id) {
    for (final MapEntry(key: seriesId, value: list) in books.entries) {
      if (list.where((one) => '${one['id']}' == id).firstOrNull
          case final book?) {
        return (seriesId, book);
      }
    }
    return null;
  }

  /// [book] as `GET /api/v1/books/{id}` answers it.
  static Map<String, Object?> _details(
    int seriesId,
    Map<String, Object?> book,
  ) => {
    'author': 'Unknown Author',
    'tags': const <String>[],
    'hand_edited': const <String>[],
    ...book,
    'series': seriesId,
    'reading_mode': 'ltr',
  }..remove('id');

  /// Changes the book [id] as the server does: a value sets its field and marks it set by hand,
  /// null empties the field — authors back to `Unknown Author` — and clears its mark.
  http.Response _changeBook(String id, Map<String, Object?> body) {
    final found = _book(id);
    if (found == null) {
      return notFound();
    }
    final (seriesId, book) = found;
    final marks = {...?book['hand_edited'] as List<Object?>?};
    for (final MapEntry(:key, :value) in body.entries) {
      switch (key) {
        case 'authors':
          book['author'] = value == null
              ? 'Unknown Author'
              : (value as List<Object?>).join(', ');
        case 'tags':
          book['tags'] = value ?? const <String>[];
        default:
          book[key] = value;
      }
      if (value == null) {
        marks.remove(key);
      } else {
        marks.add(key);
      }
    }
    book['hand_edited'] = [...marks];
    return jsonAnswer(_details(seriesId, book));
  }

  /// What [provider] — by default the series' own — finds for [query], by default the series'
  /// name.
  http.Response _found(String id, String? query, String? provider) {
    final one = _series(id);
    if (one == null) {
      return notFound();
    }
    final searched = query ?? one['name']! as String;
    final asked = provider ?? seriesProviders.first;
    return jsonAnswer({
      'provider': asked,
      'providers': seriesProviders,
      'query': searched,
      'candidates':
          candidates['$asked:$searched'] ?? candidates[searched] ?? const [],
    });
  }

  Map<String, Object?>? _keyed(String name) => providers
      .where((one) => one['name'] == name && one['needs_key'] == true)
      .firstOrNull;

  /// Takes [key] as the server does: trimmed, 1 to 200 printable ASCII characters.
  http.Response _setKey(String name, Object? key) {
    final source = _keyed(name);
    if (source == null) {
      return notFound();
    }
    if (_checked(key) == null) {
      return jsonAnswer({'error': 'invalid_provider_key'}, 400);
    }
    source['key_set'] = true;
    return http.Response('', 204);
  }

  /// Takes [contact] as the server does, as it takes a key.
  http.Response _setContact(Object? contact) {
    final checked = _checked(contact);
    if (checked == null) {
      return jsonAnswer({'error': 'invalid_metadata_contact'}, 400);
    }
    appContact = checked;
    return http.Response('', 204);
  }

  http.Response _removeContact() {
    appContact = null;
    return http.Response('', 204);
  }

  /// The settings in effect as the server answers them, every field null while mail is off.
  Map<String, Object?> _emailShown() {
    final shown = appEmail ?? serverEmail;
    return {
      'source': appEmail != null
          ? 'app'
          : serverEmail != null
          ? 'server'
          : null,
      for (final field in [
        'host',
        'port',
        'tls',
        'username',
        'from_address',
        'from_name',
      ])
        field: shown?[field],
      'password_set': shown?['password_set'] ?? false,
      'app_unreadable': emailUnreadable,
    };
  }

  /// Takes the settings as the server does, refusing a login without encryption or a password,
  /// unless one is kept; a test that needs another refusal gives it through [refuse].
  http.Response _setEmail(Map<String, Object?> body) {
    final username = (body['username'] as String?)?.trim() ?? '';
    final login = username.isNotEmpty;
    if (login && body['tls'] == 'none') {
      return jsonAnswer({'error': 'plaintext_smtp_login'}, 400);
    }
    final kept = appEmail?['password_set'] == true;
    if (login && body['password'] == null && !kept) {
      return jsonAnswer({'error': 'smtp_password_missing'}, 400);
    }
    appEmail = {
      'host': (body['host']! as String).trim(),
      'port': body['port'],
      'tls': body['tls'],
      'username': login ? username : null,
      'password_set': login,
      'from_address': (body['from_address']! as String).trim(),
      'from_name': (body['from_name']! as String).trim(),
    };
    emailUnreadable = false;
    return http.Response('', 204);
  }

  http.Response _removeEmail() {
    appEmail = null;
    emailUnreadable = false;
    return http.Response('', 204);
  }

  /// [given] trimmed, when it is 1 to 200 printable ASCII characters.
  static String? _checked(Object? given) {
    final trimmed = given is String ? given.trim() : '';
    final printable = trimmed.codeUnits.every(
      (unit) => unit >= 0x20 && unit <= 0x7e,
    );
    return trimmed.isEmpty || trimmed.length > 200 || !printable
        ? null
        : trimmed;
  }

  http.Response _removeKey(String name) {
    final source = _keyed(name);
    if (source == null) {
      return notFound();
    }
    source['key_set'] = false;
    return http.Response('', 204);
  }

  http.Response _create(Map<String, Object?> body) {
    final library = {
      'id': _nextLibraryId++,
      'name': body['name'],
      'library_type': body['library_type'],
      'description': body['description'],
      'is_sensitive': false,
      'adult_metadata': false,
    };
    libraries.add(library);
    return jsonAnswer(_counted(library), 201);
  }

  http.Response _change(
    Map<String, Object?>? row,
    Map<String, Object?> body, {
    bool counted = false,
  }) {
    if (row == null) {
      return notFound();
    }
    row.addAll(body);
    return jsonAnswer(counted ? _counted(row) : row);
  }

  http.Response _deleteLibrary(String id) {
    final library = _library(id);
    if (library == null) {
      return notFound();
    }
    libraries.remove(library);
    for (final one in series) {
      (one['library_ids']! as List<Object?>).remove(library['id']);
    }
    return http.Response('', 204);
  }

  http.Response _link(String id, String seriesId, {required bool add}) {
    final library = _library(id);
    final one = _series(seriesId);
    if (library == null || one == null) {
      return notFound();
    }
    final libraryIds = one['library_ids']! as List<Object?>;
    libraryIds.remove(library['id']);
    if (add) {
      libraryIds.add(library['id']);
    }
    return http.Response('', 204);
  }

  /// Adds the folder, scanned unless `scanned` is false, and with `create_library` its library:
  /// named `library_name`, else after the folder. A folder that isn't scanned takes no library.
  http.Response _addDirectory(Map<String, Object?> body) {
    final path = body['path']! as String;
    final scanned = body['scanned'] ?? true;
    if (scanned == false && body['create_library'] == true) {
      return jsonAnswer({'error': 'invalid_request'}, 400);
    }
    var libraryId = body['library_id'];
    if (body['create_library'] == true) {
      libraryId = _nextLibraryId++;
      libraries.add({
        'id': libraryId,
        'name':
            body['library_name'] ??
            path.split('/').lastWhere((part) => part.isNotEmpty),
        'library_type': body['library_type'],
        'description': null,
        'is_sensitive': false,
        'adult_metadata': false,
      });
    }
    final directory = {
      'id': _nextDirectoryId++,
      'path': path,
      'library_id': libraryId,
      'scanned': scanned,
    };
    directories.add(directory);
    return jsonAnswer(directory, 201);
  }

  http.Response _removeDirectory(String id) {
    final directory = directories
        .where((one) => '${one['id']}' == id)
        .firstOrNull;
    if (directory == null) {
      return notFound();
    }
    directories.remove(directory);
    return http.Response('', 204);
  }

  http.Response _deleteSeries(String id) {
    final one = _series(id);
    if (one == null) {
      return notFound();
    }
    if ((one['book_count']! as int) > 0) {
      return jsonAnswer({'error': 'series_not_empty'}, 409);
    }
    series.remove(one);
    return http.Response('', 204);
  }

  /// Merges the series `series_id` names into series [id] as the server does: its books count
  /// and its libraries go to [id], and it is removed. Answers [id] as `PATCH` does.
  http.Response _mergeSeries(String id, Map<String, Object?> body) {
    if ('${body['series_id']}' == id) {
      return jsonAnswer({'error': 'invalid_request'}, 400);
    }
    final kept = _series(id);
    final merged = _series('${body['series_id']}');
    if (kept == null || merged == null) {
      return notFound();
    }
    kept['book_count'] =
        (kept['book_count']! as int) + (merged['book_count']! as int);
    final libraryIds = kept['library_ids']! as List<Object?>;
    for (final library in merged['library_ids']! as List<Object?>) {
      if (!libraryIds.contains(library)) {
        libraryIds.add(library);
      }
    }
    series.remove(merged);
    return jsonAnswer({...kept}..remove('library_ids'));
  }
}

/// A series as `GET /api/v1/series` sends it; [foldedName] is needed only for a name with accents,
/// which the fake can't drop.
Map<String, Object?> seriesJson(
  int id,
  String name, {
  int bookCount = 1,
  List<int> libraryIds = const [],
  int? startYear,
  String? foldedName,
}) => {
  'id': id,
  'name': name,
  'description': null,
  'start_release_year': startYear,
  'end_release_year': null,
  'book_count': bookCount,
  'folded_name': foldedName ?? name.toLowerCase(),
  'library_ids': libraryIds,
};

/// A book as `GET /api/v1/series/{id}/books` sends it.
Map<String, Object?> bookJson(
  int id, {
  int? volume,
  String title = 'Berserk',
}) => {
  'id': id,
  'title': title,
  'format': 'cbz',
  'volume_number': volume,
  'chapter_number': null,
};

/// An entry as `GET /api/v1/series/{id}/metadata/candidates` sends it.
Map<String, Object?> candidateJson(
  String externalId,
  String title, {
  int? startYear,
  int? endYear,
  String? description,
  String? coverUrl,
  List<String> authors = const [],
  bool exactMatch = false,
}) => {
  'external_id': externalId,
  'title': title,
  'alternative_titles': const <String>[],
  'start_year': startYear,
  'end_year': endYear,
  'description': description,
  'cover_url': coverUrl,
  'authors': authors,
  'tags': const <String>[],
  'exact_match': exactMatch,
};

/// A library as `GET /api/v1/libraries` sends it, without its `series_count`.
Map<String, Object?> libraryJson(
  int id,
  String name, {
  String type = 'books',
  String? description,
  bool sensitive = false,
  bool adultMetadata = false,
  String? metadataProvider,
}) => {
  'id': id,
  'name': name,
  'library_type': type,
  'description': description,
  'is_sensitive': sensitive,
  'adult_metadata': adultMetadata,
  'metadata_provider': metadataProvider,
};

/// How far a bulk pass over the albums got, as its status sends it.
Map<String, Object?> albumPassProgressJson({
  int albums = 0,
  int matched = 0,
  int unmatched = 0,
  int failed = 0,
}) => {
  'albums': albums,
  'matched': matched,
  'unmatched': unmatched,
  'failed': failed,
};

/// The last bulk pass over the albums, ended [outcome]-ly.
Map<String, Object?> finishedAlbumPassJson(
  String outcome, {
  int matched = 0,
  int unmatched = 0,
  int failed = 0,
}) => {
  'scope': 'all',
  'started_at': 1_766_400_000,
  'finished_at': 1_766_400_100,
  'outcome': outcome,
  ...albumPassProgressJson(
    albums: matched + unmatched + failed,
    matched: matched,
    unmatched: unmatched,
    failed: failed,
  ),
};

/// An online source as `GET /api/v1/metadata/providers` sends it.
Map<String, Object?> providerJson(
  String name,
  List<String> libraryTypes, {
  bool needsKey = false,
  bool keySet = false,
}) => {
  'name': name,
  'library_types': libraryTypes,
  'needs_key': needsKey,
  'key_set': keySet,
};

/// The online sources as the server lists them today.
const defaultProviders = [
  {
    'name': 'anilist',
    'library_types': ['manga'],
    'needs_key': false,
    'key_set': false,
  },
  {
    'name': 'mangadex',
    'library_types': ['manga'],
    'needs_key': false,
    'key_set': false,
  },
  {
    'name': 'mangaupdates',
    'library_types': ['manga'],
    'needs_key': false,
    'key_set': false,
  },
  {
    'name': 'metron',
    'library_types': ['comics'],
    'needs_key': true,
    'key_set': false,
  },
  {
    'name': 'comicvine',
    'library_types': ['comics'],
    'needs_key': true,
    'key_set': true,
  },
  {
    'name': 'openlibrary',
    'library_types': ['books'],
    'needs_key': false,
    'key_set': false,
  },
  {
    'name': 'wikidata',
    'library_types': ['books', 'comics', 'manga'],
    'needs_key': false,
    'key_set': false,
  },
  {
    'name': 'tmdb',
    'library_types': ['movies', 'shows'],
    'needs_key': true,
    'key_set': false,
  },
  {
    'name': 'tvmaze',
    'library_types': ['shows'],
    'needs_key': false,
    'key_set': false,
  },
];

/// A folder as `GET /api/v1/directories` sends it.
Map<String, Object?> directoryJson(
  int id,
  String path, {
  int? libraryId,
  String? libraryType,
  bool scanned = true,
}) => {
  'id': id,
  'path': path,
  'library_id': libraryId,
  'library_type': libraryType,
  'scanned': scanned,
};

/// The signed-in account of a [ManageServer], unless a test gives it others.
const yourAccount = <String, Object?>{
  'id': 1,
  'username': 'alice',
  'email': 'alice@example.com',
  'email_verified': true,
  'role': 'admin',
  'created_at': 1700000000,
  'last_login': null,
  'disabled': false,
  'two_factor': false,
};

/// [time] as the server sends one: whole seconds since 1970.
int unixSeconds(DateTime time) => time.millisecondsSinceEpoch ~/ 1000;

/// An account as `GET /api/v1/users` sends it.
Map<String, Object?> userJson(
  int id,
  String username, {
  bool admin = false,
  bool emailVerified = true,
  DateTime? created,
  DateTime? lastSignIn,
  bool disabled = false,
  bool twoFactor = false,
}) => {
  'id': id,
  'username': username,
  'email': '$username@example.com',
  'email_verified': emailVerified,
  'role': admin ? 'admin' : 'member',
  'created_at': unixSeconds(created ?? DateTime(2026, 1, 2)),
  'last_login': lastSignIn == null ? null : unixSeconds(lastSignIn),
  'disabled': disabled,
  'two_factor': twoFactor,
};

/// An open invite as `GET /api/v1/invites` sends it, made by [createdBy] on [created] and good
/// for 7 days from then.
Map<String, Object?> inviteJson(
  int id, {
  String createdBy = 'alice',
  DateTime? created,
}) {
  final made = created ?? DateTime(2026, 12, 1, 10);
  return {
    'id': id,
    'created_by': createdBy,
    'created_at': unixSeconds(made),
    'expires_at': unixSeconds(made.add(const Duration(days: 7))),
  };
}

/// The status as `GET /api/v1/scan/status` sends it.
Map<String, Object?> scanStatusJson({
  Map<String, Object?>? current,
  Map<String, Object?>? pending,
  Map<String, Object?>? last,
}) => {
  'state': current == null ? 'idle' : 'running',
  'current': current,
  'pending': pending,
  'last': last,
};

/// A scan's scope of [folders] alone, as the status sends it; `'all'` is every folder.
Map<String, Object?> foldersScope(List<String> folders) => {'folders': folders};

/// The scan that runs, as the status sends it.
Map<String, Object?> runningScanJson({
  Object scope = 'all',
  List<String> triggers = const ['request'],
  DateTime? started,
  String phase = 'walking',
  int found = 0,
  int added = 0,
  int updated = 0,
  int unchanged = 0,
  int moved = 0,
  int failed = 0,
  String? book,
  int elapsedSeconds = 0,
}) => {
  'scope': scope,
  'triggers': triggers,
  'started_at': unixSeconds(started ?? DateTime(2026, 12, 6, 14)),
  'phase': phase,
  'found': found,
  'added': added,
  'updated': updated,
  'unchanged': unchanged,
  'moved': moved,
  'failed': failed,
  'book': book,
  'elapsed_seconds': elapsedSeconds,
};

/// The scan that waits, as the status sends it.
Map<String, Object?> pendingScanJson({
  Object scope = 'all',
  List<String> triggers = const ['request'],
}) => {'scope': scope, 'triggers': triggers};

/// The last scan that ended, as the status sends it: its [failures] all of them unless
/// [failureCount] counts more; without [measures], as a scan that stopped early.
Map<String, Object?> finishedScanJson({
  Object scope = 'all',
  List<String> triggers = const ['request'],
  DateTime? started,
  DateTime? finished,
  String outcome = 'completed',
  int added = 0,
  int updated = 0,
  int unchanged = 0,
  int moved = 0,
  int removed = 0,
  int? failureCount,
  List<Map<String, Object?>> failures = const [],
  Map<String, Object?>? measures,
}) => {
  'scope': scope,
  'triggers': triggers,
  'started_at': unixSeconds(started ?? DateTime(2026, 12, 6, 14)),
  'finished_at': unixSeconds(finished ?? DateTime(2026, 12, 6, 14, 5)),
  'outcome': outcome,
  'added': added,
  'updated': updated,
  'unchanged': unchanged,
  'moved': moved,
  'removed': removed,
  'failure_count': failureCount ?? failures.length,
  'failures': failures,
  'measures': measures,
};

/// Where a scan's time went, as the status sends it.
Map<String, Object?> scanMeasuresJson({
  int walkMs = 0,
  int hashMs = 0,
  int detailsMs = 0,
  int storeMs = 0,
  int threads = 1,
  int bytesHashed = 0,
  List<Map<String, Object?>> slowest = const [],
}) => {
  'walk_ms': walkMs,
  'hash_ms': hashMs,
  'details_ms': detailsMs,
  'store_ms': storeMs,
  'threads': threads,
  'bytes_hashed': bytesHashed,
  'slowest': slowest,
};

/// One of a scan's slowest books, as the status sends it.
Map<String, Object?> slowBookJson(
  String relativePath, {
  int directoryId = 1,
  String format = 'cbz',
  int? size,
  int ms = 0,
}) => {
  'directory_id': directoryId,
  'relative_path': relativePath,
  'format': format,
  'size': size,
  'ms': ms,
};

/// A problem of the last scan, as the status sends it.
Map<String, Object?> scanFailureJson(
  int directoryId,
  String relativePath,
  String errorKey,
) => {
  'directory_id': directoryId,
  'relative_path': relativePath,
  'error_key': errorKey,
};
