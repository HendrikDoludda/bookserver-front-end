import 'package:bookserver/data/api_client.dart';

/// What a file is to the scan of books, or, in a folder it doesn't scan, to another media server.
enum UploadKind {
  /// A PDF, EPUB, CBZ or `.m4b`: a book of its own.
  book,

  /// A page image: a page of the book its folder holds.
  page,

  /// The `ComicInfo.xml` of a folder of pages, read with its pages.
  comicInfo,

  /// A video, subtitle, artwork or `.nfo` file, in a folder the server doesn't scan.
  media,

  /// An audio file: a track of the audio book its folder, or the folder above its disc folder,
  /// holds.
  track,

  /// A `cover` or `folder` image beside tracks: the cover of their audio book.
  cover,
}

/// The series a previewed book joins: its id and its current name.
typedef PreviewSeries = ({int id, String name});

/// One file of an upload's preview, by its name.
sealed class FilePreview {
  const FilePreview(this.name);

  final String name;
}

/// The server would refuse the file's upload with the error key [problem], such as `file_taken`.
final class RefusedFile extends FilePreview {
  const RefusedFile(super.name, this.problem);

  final String problem;
}

/// The server takes the file; each kind of folder says in a type of its own what its scan will make
/// of it.
sealed class AcceptedFile extends FilePreview {
  const AcceptedFile(super.name);
}

/// The book the scan will make of the file once it is uploaded.
final class BookFile extends AcceptedFile {
  const BookFile(
    super.name, {
    required this.kind,
    required this.title,
    required this.series,
    required this.volume,
    required this.chapter,
  });

  final UploadKind kind;

  /// The book's title as the scan reads it from the names; a new series is named after it. A
  /// media file's name.
  final String title;

  /// The series the book joins, under its current name; null when it starts a new one.
  final PreviewSeries? series;

  final int? volume;
  final double? chapter;
}

/// A video of the movie [title].
final class MovieFile extends AcceptedFile {
  const MovieFile(
    super.name, {
    required this.title,
    required this.year,
    required this.version,
    required this.isNew,
  });

  final String title;
  final int? year;

  /// What its name says of this file beside the movie, such as `Director's Cut`.
  final String? version;

  /// Whether the library doesn't have the movie yet; else this is one more file of it.
  final bool isNew;
}

/// Where in a show a file belongs.
typedef ShowPlace = ({
  /// Null for the show as a whole.
  int? season,

  /// Empty for the season as a whole, or for an episode known by [airedOn] alone.
  List<int> episodes,
  DateTime? airedOn,
});

/// A video of one episode of [show], or of several.
final class EpisodeFile extends AcceptedFile {
  const EpisodeFile(
    super.name, {
    required this.show,
    required this.year,
    required this.place,
    required this.title,
    required this.version,
    required this.isNewShow,
    required this.isNew,
  });

  final String show;
  final int? year;
  final ShowPlace place;

  /// The episode's own title, when the name gives one.
  final String? title;
  final String? version;
  final bool isNewShow;

  /// Whether the library doesn't have all of its episodes yet.
  final bool isNew;
}

/// A subtitle of the video file named [video]; null while the folder holds none for it.
final class SubtitleFile extends AcceptedFile {
  const SubtitleFile(super.name, {required this.video, required this.language});

  final String? video;

  /// The code of its language, when its name gives one.
  final String? language;
}

/// A picture of the movie or show [title], or of the season or episode at [place]; [title] is null
/// while nothing there would show it.
final class PictureFile extends AcceptedFile {
  const PictureFile(super.name, {required this.title, required this.place});

  final String? title;
  final ShowPlace place;
}

/// A trailer of the movie or show [title]; null while there is none for it, or several could be
/// meant.
final class TrailerFile extends AcceptedFile {
  const TrailerFile(super.name, {required this.title});

  final String? title;
}

/// Where files uploaded into a folder will lie, and what the scan will make of each.
class UploadPreview {
  const UploadPreview({
    required this.folder,
    required this.newFolders,
    required this.room,
    required this.files,
  });

  /// The folder inside the added folder, `/` between its names, as it will be on disk: the
  /// existing folders spelled as the disk spells them, the rest as typed; empty for the added
  /// folder itself.
  final String folder;

  /// The folders of [folder] the upload creates, the outermost first.
  final List<String> newFolders;

  /// The bytes uploads into the folder may still take on its drive.
  final int room;

  /// One entry per name previewed, in the order they were sent.
  final List<FilePreview> files;
}

/// Puts files into the folders the server scans, for an admin: the folders inside one, what the
/// scan will make of files before they are sent, and each file itself.
class UploadApi {
  UploadApi(this._client);

  /// The most names one preview takes, as the server's `MAX_PREVIEW_NAMES`.
  static const maxPreviewNames = 500;

  // The server may take no byte for 60 s, writing a piece and then syncing, and answer 90 s after
  // the last, writing, syncing and placing the file: 30 s at most each. It waits 2 minutes for us.
  static const uploadTimeout = Duration(minutes: 2);

  final ApiClient _client;

  /// The folders inside the added folder [directoryId] at [path] — `/` between its names, empty for
  /// the added folder itself — in natural order. Refused with `not_found` when it isn't there.
  Future<List<String>> folders(
    String sessionToken,
    int directoryId,
    String path,
  ) async {
    final json = await _client.getJson(
      Uri(
        path: '/api/v1/directories/$directoryId/folders',
        queryParameters: path.isEmpty ? null : {'path': path},
      ).toString(),
      bearer: sessionToken,
    );
    return switch (json) {
      final List<Object?> names => _texts(names),
      _ => throw const FormatException('Not a list of folders.'),
    };
  }

  /// What the scan will make of [names] once uploaded into [folder] of the added folder
  /// [directoryId] — `/` between its names, empty for the added folder itself — or why each would
  /// be refused. A problem with the folder refuses the whole preview, such as `invalid_folder_name`
  /// or `directory_unavailable`; so do more than [maxPreviewNames] names, with `invalid_request`.
  Future<UploadPreview> preview(
    String sessionToken,
    int directoryId, {
    required String folder,
    required List<String> names,
  }) async {
    final json = await _client.postJson(
      '/api/v1/directories/$directoryId/upload_previews',
      body: {'folder': folder, 'names': names},
      bearer: sessionToken,
    );
    return switch (json) {
      {
        'folder': final String resolved,
        'new_folders': final List<Object?> newFolders,
        'room': final int room,
        'files': final List<Object?> files,
      } =>
        UploadPreview(
          folder: resolved,
          newFolders: _texts(newFolders),
          room: room,
          files: [for (final file in files) _file(file)],
        ),
      _ => throw const FormatException('Not an upload preview.'),
    };
  }

  /// Stores the [length] bytes [body] brings as [name] in [folder] of the added folder
  /// [directoryId], creating the folders missing on the way, and answers where it lies inside the
  /// added folder, `/` between the names. Refused as the preview would refuse it — a name taken
  /// meanwhile with `file_taken` — and with `insufficient_storage`, `file_too_large` or
  /// `upload_incomplete`; [onProgress] and [cancel] as [ApiClient.upload] has them.
  Future<String> upload(
    String sessionToken,
    int directoryId, {
    required String folder,
    required String name,
    required Stream<List<int>> body,
    required int length,
    void Function(int sent)? onProgress,
    Future<void>? cancel,
  }) async {
    final segments = [
      for (final folderName in folder.split('/'))
        if (folderName.isNotEmpty) folderName,
      name,
    ];
    final json = await _client
        .withTimeout(uploadTimeout)
        .upload(
          '/api/v1/directories/$directoryId/files/'
          '${segments.map(Uri.encodeComponent).join('/')}',
          body,
          length,
          bearer: sessionToken,
          onProgress: onProgress,
          cancel: cancel,
        );
    return switch (json) {
      {'path': final String stored} => stored,
      _ => throw const FormatException('Not a stored file.'),
    };
  }

  static FilePreview _file(Object? json) => switch (json) {
    {'name': final String name, 'problem': final String problem} => RefusedFile(
      name,
      problem,
    ),
    {
      'name': final String name,
      'kind': 'movie',
      'title': final String title,
      'year': final int? year,
      'version': final String? version,
      'is_new': final bool isNew,
    } =>
      MovieFile(name, title: title, year: year, version: version, isNew: isNew),
    {
      'name': final String name,
      'kind': 'episode',
      'show': final String show,
      'year': final int? year,
      'title': final String? title,
      'version': final String? version,
      'is_new_show': final bool isNewShow,
      'is_new': final bool isNew,
    } =>
      EpisodeFile(
        name,
        show: show,
        year: year,
        place: _place(json),
        title: title,
        version: version,
        isNewShow: isNewShow,
        isNew: isNew,
      ),
    {
      'name': final String name,
      'kind': 'subtitle',
      'video': final String? video,
      'language': final String? language,
    } =>
      SubtitleFile(name, video: video, language: language),
    {
      'name': final String name,
      'kind': 'picture',
      'title': final String? title,
    } =>
      PictureFile(name, title: title, place: _place(json)),
    {
      'name': final String name,
      'kind': 'trailer',
      'title': final String? title,
    } =>
      TrailerFile(name, title: title),
    {
      'name': final String name,
      'kind': final String kind,
      'title': final String title,
      'series': final Object? series,
      'volume': final int? volume,
      'chapter': final num? chapter,
    } =>
      BookFile(
        name,
        kind: switch (kind) {
          'book' => UploadKind.book,
          'page' => UploadKind.page,
          'comic_info' => UploadKind.comicInfo,
          'media' => UploadKind.media,
          'track' => UploadKind.track,
          'cover' => UploadKind.cover,
          _ => throw const FormatException('Not a kind of file.'),
        },
        title: title,
        series: switch (series) {
          {'id': final int id, 'name': final String seriesName} => (
            id: id,
            name: seriesName,
          ),
          null => null,
          _ => throw const FormatException('Not a series.'),
        },
        volume: volume,
        chapter: chapter?.toDouble(),
      ),
    _ => throw const FormatException('Not a previewed file.'),
  };

  static ShowPlace _place(Map<Object?, Object?> json) => switch (json) {
    {
      'season': final int? season,
      'episodes': final List<Object?> episodes,
      'aired_on': final String? airedOn,
    } =>
      (
        season: season,
        episodes: [
          for (final number in episodes)
            if (number is int)
              number
            else
              throw const FormatException('Not an episode.'),
        ],
        airedOn: airedOn == null ? null : DateTime.parse(airedOn),
      ),
    _ => throw const FormatException('Not a place in a show.'),
  };

  static List<String> _texts(List<Object?> json) => [
    for (final text in json)
      if (text is String) text else throw const FormatException('Not a text.'),
  ];
}
