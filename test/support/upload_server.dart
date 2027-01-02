import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'fake_server.dart';
import 'screens.dart';

/// Stands in for a server an admin uploads into. It answers the account as an admin's, the added
/// folders from [directories], and the folders inside one from [folders] — by the added folder's
/// id and the path inside it: `2:` for the added folder itself, `2:Berserk` for a folder in it.
///
/// A preview resolves the folder as the server does: each typed name matched to an existing folder
/// with capitals ignored, the first missing one and every one after it new. It answers each name
/// from [previews] when that holds one, else as a book starting a new series named after the file;
/// a name [stored] holds in that folder is `file_taken`. The room is [room].
///
/// A preview waits for the first of [previewHolds] while it holds one, and takes it. An upload
/// stores its bytes in [stored] and answers its path inside the added folder; while [hold] is set,
/// it waits for it first. [refuse] answers any request before all that when it gives an answer — a
/// refusal, say, or a broken connection it throws.
class UploadServer {
  UploadServer({
    this.directories = const [],
    this.folders = const {},
    this.previews = const {},
    this.room = 1000000000,
  });

  /// The added folders as `GET /api/v1/directories` sends them.
  final List<Map<String, Object?>> directories;

  /// The folders inside the added folders, as `id:path`, in the order they are listed.
  final Map<String, List<String>> folders;

  /// What a preview answers for a file by its name, besides the name.
  final Map<String, Map<String, Object?>> previews;

  /// The bytes uploads may still take.
  int room;

  /// The files uploaded, as `id:path` inside the added folder.
  final stored = <String, List<int>>{};

  /// Answers a request before anything else, when it gives an answer.
  http.Response? Function(http.Request request)? refuse;

  /// While set, an upload waits for it before storing the file.
  Completer<void>? hold;

  /// What the next previews wait for before they answer, one each.
  final previewHolds = <Completer<void>>[];

  late final FakeServer fake = bookServer(_answer);

  /// The previews asked, in order: each one's added folder, folder and names.
  List<({int directory, String folder, List<String> names})> get previewed => [
    for (final request in fake.requests)
      if (request.url.pathSegments case [
        ...,
        'directories',
        final id,
        'upload_previews',
      ])
        if (jsonDecode(request.body) case {
          'folder': final String folder,
          'names': final List<Object?> names,
        })
          (directory: int.parse(id), folder: folder, names: names.cast()),
  ];

  /// The uploads sent, in order, as `id:path` inside the added folder — refused ones too.
  List<String> get uploads => [
    for (final request in fake.requests)
      if (request.method == 'PUT') _target(request),
  ];

  /// The folders asked for, in order, as `id:path`.
  List<String> get foldersAsked => [
    for (final request in fake.requests)
      if (request.url.pathSegments case [
        ...,
        'directories',
        final id,
        'folders',
      ])
        '$id:${request.url.queryParameters['path'] ?? ''}',
  ];

  Future<http.Response> _answer(http.Request request) async {
    if (refuse?.call(request) case final refusal?) {
      return refusal;
    }
    return switch ((
      request.method,
      request.url.pathSegments.skip(2).toList(),
    )) {
      ('GET', ['account']) => jsonAnswer({
        'id': 1,
        'username': 'alice',
        'email': 'alice@example.com',
        'email_verified': true,
        'role': 'admin',
        'created_at': 1700000000,
        'last_login': null,
      }),
      ('GET', ['directories']) => jsonAnswer(directories),
      ('GET', ['directories', final id, 'folders']) =>
        switch (folders['$id:${request.url.queryParameters['path'] ?? ''}']) {
          final names? => jsonAnswer(names),
          null => notFound(),
        },
      ('POST', ['directories', final id, 'upload_previews']) => await _held(
        () => _preview(
          int.parse(id),
          jsonDecode(request.body) as Map<String, Object?>,
        ),
      ),
      ('PUT', ['directories', _, 'files', ...]) => await _store(request),
      _ => notFound(),
    };
  }

  /// [answer], once the first of [previewHolds] lets it.
  Future<http.Response> _held(http.Response Function() answer) async {
    if (previewHolds.isNotEmpty) {
      await previewHolds.removeAt(0).future;
    }
    return answer();
  }

  http.Response _preview(int id, Map<String, Object?> body) {
    if (!directories.any((directory) => directory['id'] == id)) {
      return notFound();
    }
    final (folder, made) = _resolve(id, body['folder']! as String);
    return jsonAnswer({
      'folder': folder,
      'new_folders': made,
      'room': room,
      'files': [
        for (final name in (body['names']! as List<Object?>).cast<String>())
          if (_taken(id, folder, name))
            {'name': name, 'problem': 'file_taken'}
          else
            {
              'name': name,
              ...previews[name] ??
                  {
                    'kind': 'book',
                    'title': name.split('.').first,
                    'series': null,
                    'volume': null,
                    'chapter': null,
                  },
            },
      ],
    });
  }

  /// [typed] inside the added folder [id] as it lies on disk, and the folders of it that are new.
  (String, List<String>) _resolve(int id, String typed) {
    final resolved = <String>[];
    final made = <String>[];
    for (final name in typed.split('/')) {
      if (name.isEmpty) {
        continue;
      }
      final existing = made.isEmpty
          ? folders['$id:${resolved.join('/')}'] ?? const <String>[]
          : const <String>[];
      final found = existing
          .where((one) => one.toLowerCase() == name.toLowerCase())
          .firstOrNull;
      resolved.add(found ?? name);
      if (found == null) {
        made.add(name);
      }
    }
    return (resolved.join('/'), made);
  }

  bool _taken(int id, String folder, String name) {
    final path = '$id:${folder.isEmpty ? name : '$folder/$name'}'.toLowerCase();
    return stored.keys.any((one) => one.toLowerCase() == path);
  }

  Future<http.Response> _store(http.Request request) async {
    if (hold case final hold?) {
      await hold.future;
    }
    final target = _target(request);
    stored[target] = request.bodyBytes;
    return jsonAnswer({'path': target.substring(target.indexOf(':') + 1)}, 201);
  }

  /// The upload [request]'s target as `id:path`.
  static String _target(http.Request request) {
    final segments = request.url.pathSegments;
    final at = segments.indexOf('files');
    return '${segments[at - 1]}:${segments.skip(at + 1).join('/')}';
  }
}

/// A preview's answer for a book file: the series it joins, if any, and its numbers.
Map<String, Object?> bookPreviewJson(
  String title, {
  (int, String)? series,
  int? volume,
  num? chapter,
  String kind = 'book',
}) => {
  'kind': kind,
  'title': title,
  'series': switch (series) {
    (final id, final name) => {'id': id, 'name': name},
    null => null,
  },
  'volume': volume,
  'chapter': chapter,
};

/// A preview's answer for a video in a folder of movies.
Map<String, Object?> moviePreviewJson(
  String title, {
  int? year,
  String? version,
  bool isNew = true,
}) => {
  'kind': 'movie',
  'title': title,
  'year': year,
  'version': version,
  'is_new': isNew,
};

/// A preview's answer for a video in a folder of shows.
Map<String, Object?> episodePreviewJson(
  String show, {
  int? year,
  int? season,
  List<int> episodes = const [],
  String? airedOn,
  String? title,
  String? version,
  bool isNewShow = false,
  bool isNew = true,
}) => {
  'kind': 'episode',
  'show': show,
  'year': year,
  'season': season,
  'episodes': episodes,
  'aired_on': airedOn,
  'title': title,
  'version': version,
  'is_new_show': isNewShow,
  'is_new': isNew,
};

/// A preview's answer for a subtitle; without [video], it belongs to none yet.
Map<String, Object?> subtitlePreviewJson({String? video, String? language}) => {
  'kind': 'subtitle',
  'video': video,
  'language': language,
};

/// A preview's answer for a picture beside videos; without [title], it belongs to nothing yet.
Map<String, Object?> picturePreviewJson({
  String? title,
  int? season,
  List<int> episodes = const [],
}) => {
  'kind': 'picture',
  'title': title,
  'season': season,
  'episodes': episodes,
  'aired_on': null,
};

/// A preview's answer for a trailer; without [title], it belongs to nothing yet.
Map<String, Object?> trailerPreviewJson({String? title}) => {
  'kind': 'trailer',
  'title': title,
};

/// A preview's answer for a file the server would refuse with [problem].
Map<String, Object?> refusedPreviewJson(String problem) => {'problem': problem};
