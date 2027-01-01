import 'dart:math' as math;
import 'dart:ui' show Size;

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/library_type.dart';
import 'package:flutter/foundation.dart' show immutable;

class Library {
  const Library({
    required this.id,
    required this.name,
    required this.seriesCount,
    this.bookCount = 0,
    this.finishedCount = 0,
    this.type = LibraryType.others,
    this.mode,
  });

  final int id;
  final String name;

  /// How many series the library holds.
  final int seriesCount;

  /// How many books its series hold, and how many of them the signed-in user finished.
  final int bookCount;
  final int finishedCount;

  /// What the library holds.
  final LibraryType type;

  /// The mode the signed-in user chose for the library's series; null for none.
  final ReadingMode? mode;
}

class Series {
  const Series({
    required this.id,
    required this.name,
    required this.bookCount,
    this.finishedCount = 0,
    this.description,
    this.startYear,
    this.endYear,
    this.score,
    this.metadataProvider,
    this.initial,
    this.foldedName,
    this.authors = const [],
    this.tags = const [],
    this.handEdited = const {},
    this.sensitive,
    this.librarySensitive = false,
    this.libraryIds = const [],
    this.planned,
    this.scores,
  });

  final int id;
  final String name;

  /// How many books the series holds.
  final int bookCount;

  /// How many of them the signed-in user finished.
  final int finishedCount;

  /// Plain text.
  final String? description;

  /// Its first and last years of release.
  final int? startYear;
  final int? endYear;

  /// What its online source's users make of it, 0 to 100.
  final int? score;

  /// The server's name of the online source its details came from; null for none. Only a series'
  /// own answer carries it.
  final String? metadataProvider;

  /// The letter the A–Z bar lists it under, `A` to `Z` or `#`, as the server files its name; null
  /// from a server that doesn't.
  final String? initial;

  /// Its name as the server sorts it: lowercased, its accents dropped. Only a series' own answer
  /// carries it; null without, and from a server from before it.
  final String? foldedName;

  /// Its books' authors, a name each, and their tags: each once, in the order its books first name
  /// them. Only a series' own answer carries them; a list's series have none.
  final List<String> authors;
  final List<String> tags;

  /// Its fields an admin set by hand. Only a series' own answer carries them.
  final Set<HandField> handEdited;

  /// Whether an admin marked it sensitive, so it is never looked up online, and whether one of its
  /// libraries is, which keeps it offline whatever its own flag says. Only a series' own answer
  /// carries them; [sensitive] is null without it, and from a server from before the flag.
  final bool? sensitive;
  final bool librarySensitive;

  /// The libraries it is in, by id. Only a search's series and the planned ones carry them.
  final List<int> libraryIds;

  /// Whether it is on the signed-in user's plan to read; null from a server without plans.
  final bool? planned;

  /// The users' own scores for it. Only a series' own answer carries them.
  final SeriesScores? scores;
}

/// The users' own scores for a series: the signed-in user's, and every user's averaged.
class SeriesScores {
  const SeriesScores({this.mine, this.average, this.count = 0});

  /// 1 to 10; null until the signed-in user scores the series.
  final int? mine;

  /// To one decimal; null while nobody scored the series.
  final double? average;

  /// How many users scored the series.
  final int count;
}

/// What a search found: series, then books, each best first.
class SearchResults {
  const SearchResults({required this.series, required this.books});

  /// Those whose name holds the search's words, or one of whose books holds them in its title,
  /// authors or tags.
  final List<Series> series;

  /// Those holding the words in any of their details whose series isn't among [series], each
  /// with its series' name.
  final List<Book> books;
}

/// A field of a book or a series an admin set by hand, which no scan or online source changes
/// until it is emptied.
enum HandField {
  displayTitle('display_title'),
  authors('authors'),
  description('description'),
  tags('tags'),
  volume('volume_number'),
  chapter('chapter_number'),
  startYear('start_release_year'),
  endYear('end_release_year'),
  cover('cover');

  const HandField(this.serverName);

  /// What the server calls it.
  final String serverName;

  /// The field the server calls [name]; null for one this version of the app doesn't know.
  static HandField? fromServer(String name) =>
      values.where((field) => field.serverName == name).firstOrNull;
}

/// Which way an order runs.
enum SortDirection {
  /// From the front: A to Z, the oldest, the fewest, the lowest first.
  ascending('asc'),

  /// From the back: Z to A, the newest, the most, the highest first.
  descending('desc');

  const SortDirection(this.serverName);

  /// What the server calls it.
  final String serverName;
}

/// The order a library's series come in.
enum SeriesOrder {
  /// By name: the names starting with a digit, a sign or another script, then A to Z.
  name('name', SortDirection.ascending),

  /// By when its newest book was added; the series without books last either way.
  added('added', SortDirection.descending),

  /// By its first year of release; the series without one last either way.
  year('year', SortDirection.descending),

  /// By its number of books.
  books('books', SortDirection.descending),

  /// By the score from its online source's users; the series without one last either way.
  score('score', SortDirection.descending),

  /// By the signed-in user's own score; the series they didn't score last either way.
  myScore('my_score', SortDirection.descending),

  /// By when its most recently changed book's file was modified on disk; the series without such
  /// a date last either way.
  modified('modified', SortDirection.descending);

  const SeriesOrder(this.serverName, this.start);

  /// What the server calls it.
  final String serverName;

  /// The way it runs once picked, as the server runs it without a direction.
  final SortDirection start;
}

/// The order a series' books come in.
enum BookOrder {
  /// By volume, then chapter.
  readingOrder('reading_order', SortDirection.ascending),

  /// By title; the books of one title in reading order either way.
  title('title', SortDirection.ascending),

  /// By when the book was added.
  added('added', SortDirection.descending),

  /// By when its file was modified on disk; the books without such a date last either way, the
  /// books of one date in reading order.
  modified('modified', SortDirection.descending);

  const BookOrder(this.serverName, this.start);

  /// What the server calls it.
  final String serverName;

  /// The way it runs once picked, as the server runs it without a direction.
  final SortDirection start;
}

/// Which books or series a list shows, by whether the signed-in user finished them.
enum ReadFilter { all, unfinished, finished }

/// What a library's series list leaves out: nothing, or every series a filter turns away.
@immutable
class SeriesFilters {
  const SeriesFilters({this.read = ReadFilter.all, this.tag, this.author});

  static const none = SeriesFilters();

  final ReadFilter read;

  /// Only the series with a book that has this tag.
  final String? tag;

  /// Only the series with a book by this author.
  final String? author;

  /// Whether a filter is on.
  bool get any => read != ReadFilter.all || tag != null || author != null;

  SeriesFilters withRead(ReadFilter read) =>
      SeriesFilters(read: read, tag: tag, author: author);

  SeriesFilters withTag(String? tag) =>
      SeriesFilters(read: read, tag: tag, author: author);

  SeriesFilters withAuthor(String? author) =>
      SeriesFilters(read: read, tag: tag, author: author);

  @override
  bool operator ==(Object other) =>
      other is SeriesFilters &&
      other.read == read &&
      other.tag == tag &&
      other.author == author;

  @override
  int get hashCode => Object.hash(read, tag, author);
}

/// A place in a book: [position], from 0, of the [total] its reader counts — pages, or a flowing
/// EPUB's blocks.
typedef Place = ({int position, int total});

/// The signed-in user's progress in a book: their place, and whether they finished it.
class Progress {
  const Progress({this.place, this.finished = false});

  /// No place, unfinished: a book never opened.
  static const none = Progress();

  /// Null for a book never opened, or only marked by hand.
  final Place? place;
  final bool finished;

  /// Where a reader that counts [total] places opens the book: at its place — moved in proportion
  /// when it was counted out of another total — or at the start, for a book finished or never
  /// opened.
  int openAt(int total) {
    final place = this.place;
    if (finished || place == null || total < 1) {
      return 0;
    }
    if (place.total == total) {
      return math.min(place.position, total - 1);
    }
    return math.min(place.position * total ~/ place.total, total - 1);
  }
}

/// A place to open a book at in place of the user's own, such as a checkpoint's: [position] of
/// [total] — a flowing EPUB's blocks — or, without a total, the page [position].
typedef StartAt = ({int position, int? total});

/// Where a reader that counts [total] places opens a book: at [start] when given — moved in
/// proportion when it was counted out of another total — else where [progress] says
/// ([Progress.openAt]).
int openingOf(Progress progress, StartAt? start, int total) => switch (start) {
  null => progress.openAt(total),
  (:final position, total: final counted) => Progress(
    place: (position: position, total: counted ?? total),
  ).openAt(total),
};

/// What kind of file a book is, which decides the reader that opens it.
enum BookFormat {
  pdf,
  epub,
  cbz,
  imageComic,

  /// An audio book in one file, such as an `.m4b`.
  audio,

  /// An audio book in a folder of tracks, which may sit in disc folders.
  audioFolder,

  /// A format this version of the app has no reader for.
  unsupported;

  static BookFormat fromServer(String value) => switch (value) {
    'pdf' => pdf,
    'epub' => epub,
    'cbz' => cbz,
    'image_comic' => imageComic,
    'audio' => audio,
    'audio_folder' => audioFolder,
    _ => unsupported,
  };

  /// Whether it is listened to rather than read: its places are milliseconds, not pages.
  bool get isAudio => this == audio || this == audioFolder;
}

class Book {
  const Book({
    required this.id,
    required this.title,
    required this.format,
    this.displayTitle,
    this.volume,
    this.chapter,
    this.progress = Progress.none,
    this.seriesName,
    this.author,
    this.tags = const [],
    this.fileSize,
    this.pageCount,
    this.durationMs,
    this.narrator,
  });

  final int id;

  /// Parsed from its file's name: it places the book in its series.
  final String title;

  /// In bytes; null when the server couldn't tell, and from a server too old to send it.
  final int? fileSize;

  /// Its pages: a PDF's, a comic's, a fixed-layout EPUB's; null for a flowing EPUB, and while the
  /// server hasn't counted them.
  final int? pageCount;

  /// An audio book's length in milliseconds; null for any other book, and when the server couldn't
  /// read it.
  final int? durationMs;

  /// An audio book's narrators joined by ", ", as its tags name them; null for none.
  final String? narrator;

  /// Whether its places are pages rather than a flowing EPUB's blocks or an audio book's
  /// milliseconds, as the server tells them apart: an EPUB is flowing while it has no pages counted.
  bool get hasPages =>
      !format.isAudio && (format != BookFormat.epub || pageCount != null);

  /// The title its file or its online source gives it; null while neither does, and from a server
  /// too old to send one.
  final String? displayTitle;
  final BookFormat format;
  final int? volume;

  /// What the book is called: its display title, else [title].
  String get shownTitle => displayTitle ?? title;

  /// As the server stores it: the server's `Unknown Author` when its file names none.
  final String? author;
  final List<String> tags;

  /// The name of the book's series, where a list of books from several series names it.
  final String? seriesName;

  /// A chapter can be a decimal one: 1.5 lies between chapters 1 and 2.
  final num? chapter;

  /// The signed-in user's progress in it.
  final Progress progress;
}

/// How a book's pages run: right to left, left to right, or top to bottom in one scrolling
/// column.
enum ReadingMode {
  rtl,
  ltr,
  continuous;

  /// The mode the server calls [value]; null for one this version of the app doesn't know.
  static ReadingMode? fromServer(String value) => switch (value) {
    'rtl' => rtl,
    'ltr' => ltr,
    'continuous' => continuous,
    _ => null,
  };
}

/// What the server knows about one book beyond the series' list.
class BookDetails {
  const BookDetails({
    required this.seriesId,
    required this.mode,
    this.progress = Progress.none,
    this.description,
    this.format = BookFormat.unsupported,
    this.fileName,
    this.fileSize,
    this.pageCount,
    this.wordCount,
    this.durationMs,
    this.narrator,
    this.displayTitle,
    this.author,
    this.tags = const [],
    this.volume,
    this.chapter,
    this.handEdited = const {},
  });

  /// Null for a book outside any series.
  final int? seriesId;

  final BookFormat format;

  /// The last part of its file's path — `Hellboy V1.cbz`, an image folder's own name; null from a
  /// server too old to send it.
  final String? fileName;

  /// In bytes; null when the server couldn't tell.
  final int? fileSize;

  /// Its pages: a PDF's, a comic's, a fixed-layout EPUB's; null for a flowing EPUB, and while the
  /// server hasn't counted them.
  final int? pageCount;

  /// A flowing EPUB's words; null for any other book, and while the server hasn't counted them.
  final int? wordCount;

  /// An audio book's length in milliseconds; null for any other book, and when the server couldn't
  /// read it.
  final int? durationMs;

  /// An audio book's narrators joined by ", ", as its tags name them; null for none.
  final String? narrator;

  /// The mode the signed-in user reads the book in; null for one this version of the app doesn't
  /// know, which a reader reads as its own default.
  final ReadingMode? mode;

  /// The signed-in user's progress in it.
  final Progress progress;

  /// What the book is about, as plain text; null for none.
  final String? description;

  /// The title its file, its online source or an admin gives it; null while none does.
  final String? displayTitle;

  /// Its authors' names joined by ", ", as the server stores them: the server's `Unknown Author`
  /// when none is known.
  final String? author;
  final List<String> tags;
  final int? volume;
  final num? chapter;

  /// Its fields an admin set by hand; none from a server too old to send them.
  final Set<HandField> handEdited;

  /// These details with [progress] in place of their own.
  BookDetails withProgress(Progress progress) => BookDetails(
    seriesId: seriesId,
    mode: mode,
    progress: progress,
    description: description,
    format: format,
    fileName: fileName,
    fileSize: fileSize,
    pageCount: pageCount,
    wordCount: wordCount,
    durationMs: durationMs,
    narrator: narrator,
    displayTitle: displayTitle,
    author: author,
    tags: tags,
    volume: volume,
    chapter: chapter,
    handEdited: handEdited,
  );
}

/// One page of a CBZ or image-folder book.
class BookPage {
  const BookPage({required this.number, this.size});

  /// Counted from 1, as [pagePath] takes it.
  final int number;

  /// The picture's width and height in pixels, as the server read them from its header; null
  /// when it couldn't.
  final Size? size;
}

/// One track of an audio book: [number] from 1, as [trackPath] takes it; [fileName] after its disc
/// folder's in a book of discs, `CD1/01.flac`; [durationMs] null when the server couldn't read it.
typedef BookTrack = ({int number, String fileName, int? durationMs});

/// A chapter an audio book's file marks: it starts [startMs] into track [track], counted from 1;
/// [name] is null for one the file leaves unnamed.
typedef TrackChapter = ({int track, int startMs, String? name});

/// An audio book's tracks in play order, and its chapters in the book's order.
typedef BookTracks = ({List<BookTrack> tracks, List<TrackChapter> chapters});

/// An audio book's tracks as `GET /books/{id}/tracks` answers them; a [FormatException] for
/// anything else, tracks not numbered from 1 in play order, and chapters out of the book's order
/// or of a track it doesn't have.
BookTracks bookTracksFrom(Object? json) {
  if (json case {
    'tracks': final List<Object?> tracks,
    'chapters': final List<Object?> chapters,
  }) {
    final read = [
      for (final (index, entry) in tracks.indexed)
        switch (entry) {
          {'number': final int number, 'file_name': final String fileName}
              when number == index + 1 =>
            (
              number: number,
              fileName: fileName,
              durationMs: _countAt(entry, 'duration_ms'),
            ),
          _ => throw const FormatException('Not a track in its place.'),
        },
    ];
    final marked = <TrackChapter>[];
    for (final entry in chapters) {
      final chapter = switch (entry) {
        {
          'track': final int track,
          'start_ms': final int startMs,
          'name': final String? name,
        }
            when track >= 1 && track <= read.length && startMs >= 0 =>
          (track: track, startMs: startMs, name: name),
        _ => throw const FormatException('Not a chapter of these tracks.'),
      };
      if (marked.lastOrNull case final before?
          when chapter.track < before.track ||
              chapter.track == before.track &&
                  chapter.startMs < before.startMs) {
        throw const FormatException('Chapters out of order.');
      }
      marked.add(chapter);
    }
    return (tracks: read, chapters: marked);
  }
  throw const FormatException('Not a track list.');
}

/// A chapter an admin added to a book by hand: its name, and the page it starts on, counted from 0
/// as the readers count pages.
typedef Chapter = ({int id, String name, int page});

/// A chapter as the server sends one; a [FormatException] for anything else.
Chapter chapterFrom(Object? json) => switch (json) {
  {'id': int id, 'name': String name, 'page': int page} => (
    id: id,
    name: name,
    page: page,
  ),
  _ => throw const FormatException('Not a chapter.'),
};

/// A place an admin marked in a book where an arc of its series starts, or a sub-arc of the arc
/// [parentId]: [position] from 0 of [total] — a flowing EPUB's blocks when it was marked — or, without
/// a total, the page [position].
typedef Checkpoint = ({
  int id,
  int bookId,
  int position,
  int? total,
  String name,
  String? description,
  int? parentId,
});

/// A checkpoint as the server sends one; a [FormatException] for anything else, a place outside
/// its total among it.
Checkpoint checkpointFrom(Object? json) => switch (json) {
  {
    'id': int id,
    'book_id': int bookId,
    'position': int position,
    'total': int? total,
    'name': String name,
    'description': String? description,
    'parent_id': int? parentId,
  }
      when position >= 0 && (total == null || position < total) =>
    (
      id: id,
      bookId: bookId,
      position: position,
      total: total,
      name: name,
      description: description,
      parentId: parentId,
    ),
  _ => throw const FormatException('Not a checkpoint.'),
};

/// A series as the server sends one, in a list or as its own answer; a [FormatException] for
/// anything else.
Series seriesFrom(Object? entry) => switch (entry) {
  {'id': int id, 'name': String name, 'book_count': int count} => Series(
    id: id,
    name: name,
    bookCount: count,
    finishedCount: switch (entry) {
      {'finished_count': int finished} => finished,
      _ => 0,
    },
    description: switch (entry) {
      {'description': String description} => description,
      _ => null,
    },
    startYear: switch (entry) {
      {'start_release_year': int year} => year,
      _ => null,
    },
    endYear: switch (entry) {
      {'end_release_year': int year} => year,
      _ => null,
    },
    score: switch (entry) {
      {'score': int score} => score,
      _ => null,
    },
    metadataProvider: switch (entry) {
      {'metadata_provider': String provider} => provider,
      _ => null,
    },
    initial: switch (entry) {
      {'initial': String initial} => initial,
      _ => null,
    },
    foldedName: switch (entry) {
      {'folded_name': String folded} => folded,
      _ => null,
    },
    authors: switch (entry) {
      {'authors': List<Object?> authors} => [
        for (final author in authors)
          if (author is String) author,
      ],
      _ => const [],
    },
    tags: switch (entry) {
      {'tags': List<Object?> tags} => [
        for (final tag in tags)
          if (tag is String) tag,
      ],
      _ => const [],
    },
    handEdited: _handEditedIn(entry),
    sensitive: switch (entry) {
      {'is_sensitive': bool sensitive} => sensitive,
      _ => null,
    },
    librarySensitive: switch (entry) {
      {'library_sensitive': bool sensitive} => sensitive,
      _ => false,
    },
    libraryIds: switch (entry) {
      {'library_ids': List<Object?> ids} => [
        for (final id in ids)
          if (id is int) id,
      ],
      _ => const [],
    },
    planned: switch (entry) {
      {'planned': bool planned} => planned,
      _ => null,
    },
    scores: switch (entry) {
      {'score_count': int _} => scoresFrom(entry),
      _ => null,
    },
  ),
  _ => throw const FormatException('Not a series.'),
};

/// A series' scores as its own answer and a change to the signed-in user's score carry them; a
/// [FormatException] for anything else.
SeriesScores scoresFrom(Object? json) => switch (json) {
  {'score_count': int count} => SeriesScores(
    mine: switch (json) {
      {'my_score': int mine} => mine,
      _ => null,
    },
    // JSON doesn't tell 8.0 from 8.
    average: switch (json) {
      {'average_score': num average} => average.toDouble(),
      _ => null,
    },
    count: count,
  ),
  _ => throw const FormatException('Not the scores of a series.'),
};

/// A book as the server lists one — or as its own answer has it, with its `id` added; a
/// [FormatException] for anything else.
Book bookFrom(Object? entry) => switch (entry) {
  {
    'id': int id,
    'title': String title,
    'format': String format,
    'volume_number': int? volume,
    'chapter_number': num? chapter,
  } =>
    Book(
      id: id,
      title: title,
      displayTitle: _textAt(entry, 'display_title'),
      format: BookFormat.fromServer(format),
      volume: volume,
      chapter: chapter,
      progress: _progressIn(entry),
      seriesName: switch (entry) {
        {'series_name': String name} => name,
        _ => null,
      },
      author: switch (entry) {
        {'author': String author} => author,
        _ => null,
      },
      tags: switch (entry) {
        {'tags': List<Object?> tags} => [
          for (final tag in tags)
            if (tag is String) tag,
        ],
        _ => const [],
      },
      fileSize: _countAt(entry, 'file_size'),
      pageCount: _countAt(entry, 'page_count'),
      durationMs: _countAt(entry, 'duration_ms'),
      narrator: _textAt(entry, 'narrator'),
    ),
  _ => throw const FormatException('Not a book.'),
};

/// A book's own answer, `GET /books/{id}`; a [FormatException] for anything else.
BookDetails bookDetailsFrom(Object? json) {
  if (json case {
    'series': final int? series,
    'reading_mode': final String mode,
  }) {
    return BookDetails(
      seriesId: series,
      mode: ReadingMode.fromServer(mode),
      progress: _progressIn(json),
      description: _textAt(json, 'description'),
      format: switch (json) {
        {'format': final String format} => BookFormat.fromServer(format),
        _ => BookFormat.unsupported,
      },
      fileName: _textAt(json, 'file_name'),
      fileSize: _countAt(json, 'file_size'),
      pageCount: _countAt(json, 'page_count'),
      wordCount: _countAt(json, 'word_count'),
      durationMs: _countAt(json, 'duration_ms'),
      narrator: _textAt(json, 'narrator'),
      displayTitle: _textAt(json, 'display_title'),
      author: _textAt(json, 'author'),
      tags: switch (json) {
        {'tags': List<Object?> tags} => [
          for (final tag in tags)
            if (tag is String) tag,
        ],
        _ => const [],
      },
      volume: switch (json) {
        {'volume_number': final int volume} => volume,
        _ => null,
      },
      chapter: switch (json) {
        {'chapter_number': final num chapter} => chapter,
        _ => null,
      },
      handEdited: _handEditedIn(json),
    );
  }
  throw const FormatException('Not a book.');
}

/// A page as `GET /books/{id}/pages` lists one; a [FormatException] for anything else.
BookPage pageFrom(Object? entry) => switch (entry) {
  {'number': int number, 'width': int width, 'height': int height}
      when width > 0 && height > 0 =>
    BookPage(number: number, size: Size(width.toDouble(), height.toDouble())),
  {'number': int number} => BookPage(number: number),
  _ => throw const FormatException('Not a page.'),
};

/// The pages `GET /books/{id}/pages` answers, in reading order; a [FormatException] for anything
/// else.
List<BookPage> pagesFrom(Object? json) => switch (json) {
  final List<Object?> entries => [for (final entry in entries) pageFrom(entry)],
  _ => throw const FormatException('Not a page list.'),
};

/// The progress `PATCH /books/{id}/progress` answers, as the server stored it; a
/// [FormatException] for anything else.
Progress progressFrom(Object? json) => switch (json) {
  {
    'position': final int position,
    'total': final int total,
    'finished': final bool finished,
  } =>
    Progress(place: (position: position, total: total), finished: finished),
  {'finished': final bool finished} => Progress(finished: finished),
  _ => throw const FormatException('Not a progress.'),
};

/// The fields an answer names as set by hand, but those this version of the app doesn't know;
/// none for an answer without them.
Set<HandField> _handEditedIn(Object? entry) => switch (entry) {
  {'hand_edited': List<Object?> names} => {
    for (final name in names)
      if (name is String) ?HandField.fromServer(name),
  },
  _ => const {},
};

/// The text a book's answer carries under [key]; null for none, a blank one, and an answer
/// without it.
String? _textAt(Object? entry, String key) {
  final value = entry is Map ? entry[key] : null;
  return value is String && value.trim().isNotEmpty ? value : null;
}

/// The count a book's answer carries under [key]; null for none, and an answer without it.
int? _countAt(Object? entry, String key) {
  final value = entry is Map ? entry[key] : null;
  return value is int && value >= 0 ? value : null;
}

/// The progress a book's answer carries; none for an answer without it.
Progress _progressIn(Object? json) => switch (json) {
  {
    'progress': {
      'position': final int position,
      'total': final int total,
      'finished': final bool finished,
    },
  } =>
    Progress(place: (position: position, total: total), finished: finished),
  {'progress': {'finished': final bool finished}} => Progress(
    finished: finished,
  ),
  _ => Progress.none,
};

/// What a cover belongs to. A series or library without a cover of its own shows its first
/// book's.
enum CoverKind { book, series, library }

/// Where the cover of the [kind] with [id] is.
String coverPath(CoverKind kind, int id) => '/api/v1/covers/${kind.name}/$id';

/// Where the file of the book [bookId] is, which the server also serves in byte ranges.
String bookFilePath(int bookId) => '/api/v1/books/$bookId/file';

/// Where page [number] of the CBZ or image-folder book [bookId] is, counted from 1.
String pagePath(int bookId, int number) =>
    '/api/v1/books/$bookId/pages/$number';

/// Where track [number] of the audio book [bookId] is, counted from 1, which the server also
/// serves in byte ranges. A book in one file is its own track 1.
String trackPath(int bookId, int number) =>
    '/api/v1/books/$bookId/tracks/$number';

/// The way from the libraries to a book: the libraries, a library's series, a series and its books
/// in reading order, a book's details and the pages of a book made of images, and a search across
/// them; the mode a series is read in, and the series the user plans to read.
class BrowseApi {
  BrowseApi(this._client);

  final ApiClient _client;

  /// The libraries books and music read; one of another module's is left out.
  Future<List<Library>> libraries(String sessionToken) async => [
    ...(await _list('/api/v1/libraries', sessionToken, _bookLibrary)).nonNulls,
  ];

  static Library? _bookLibrary(Object? entry) => switch (entry) {
    {'id': int id, 'name': String name, 'series_count': int count} => Library(
      id: id,
      name: name,
      seriesCount: count,
      bookCount: switch (entry) {
        {'book_count': int books} => books,
        _ => 0,
      },
      finishedCount: switch (entry) {
        {'finished_count': int finished} => finished,
        _ => 0,
      },
      type: switch (entry) {
        {'library_type': String type} => LibraryType.fromServer(type),
        _ => LibraryType.others,
      },
      mode: switch (entry) {
        {'reading_mode': String mode} => ReadingMode.fromServer(mode),
        _ => null,
      },
    ),
    // Music, photos, reports and video add no fields of their own to their libraries; their routes
    // are their own.
    {
      'id': int id,
      'name': String name,
      'library_type':
          final String type &&
          ('music' || 'photos' || 'reports' || 'movies' || 'shows'),
    } =>
      Library(
        id: id,
        name: name,
        seriesCount: 0,
        type: LibraryType.fromServer(type),
      ),
    // Only books adds `series_count` to a library, and its routes answer 404 for any other.
    {'id': int _, 'name': String _} && final Map<Object?, Object?> other
        when !other.containsKey('series_count') =>
      null,
    _ => throw const FormatException('Not a library.'),
  };

  /// The series of library [libraryId] that the [filters] leave, in [order], running [direction]'s
  /// way — without one, the way the order starts.
  Future<List<Series>> seriesOf(
    int libraryId,
    String sessionToken, {
    SeriesOrder order = SeriesOrder.name,
    SortDirection? direction,
    SeriesFilters filters = SeriesFilters.none,
  }) => _list(
    _withQuery('/api/v1/libraries/$libraryId/series', {
      if (order != SeriesOrder.name) 'sort': order.serverName,
      if (direction != null && direction != order.start)
        'direction': direction.serverName,
      'finished': ?_finished(filters.read),
      'tag': ?filters.tag,
      'author': ?filters.author,
    }),
    sessionToken,
    seriesFrom,
  );

  /// The series [seriesId] as its own answer has it: with its description, and its books' authors
  /// and tags.
  Future<Series> series(int seriesId, String sessionToken) async =>
      seriesFrom(await seriesAnswer(seriesId, sessionToken));

  /// The series [seriesId]'s own answer as the server sent it, for a caller that keeps it; [series]
  /// reads it.
  Future<Object?> seriesAnswer(int seriesId, String sessionToken) =>
      _client.getJson('/api/v1/series/$seriesId', bearer: sessionToken);

  /// The books of series [seriesId] that [read] leaves, in [order], running [direction]'s way —
  /// without one, the way the order starts.
  Future<List<Book>> booksOf(
    int seriesId,
    String sessionToken, {
    BookOrder order = BookOrder.readingOrder,
    SortDirection? direction,
    ReadFilter read = ReadFilter.all,
  }) => _list(
    _withQuery('/api/v1/series/$seriesId/books', {
      if (order != BookOrder.readingOrder) 'sort': order.serverName,
      if (direction != null && direction != order.start)
        'direction': direction.serverName,
      'finished': ?_finished(read),
    }),
    sessionToken,
    bookFrom,
  );

  /// The book after book [bookId] in its series' reading order, as [booksOf] lists it; null for a
  /// series' last book and for a book in no series.
  Future<Book?> nextBook(int bookId, String sessionToken) async {
    final json = await _client.getJson(
      '/api/v1/books/$bookId/next',
      bearer: sessionToken,
    );
    return json == null ? null : bookFrom(json);
  }

  /// The book of series [seriesId] the user is on, as [booksOf] lists it: the one they read last
  /// while unfinished, else the next unfinished one, else the first; null for a series without
  /// books.
  Future<Book?> currentBook(int seriesId, String sessionToken) async {
    final json = await _client.getJson(
      '/api/v1/series/$seriesId/current_book',
      bearer: sessionToken,
    );
    return json == null ? null : bookFrom(json);
  }

  /// The checkpoints in series [seriesId]'s volumes, in the order [booksOf] lists them by default,
  /// each volume's by place.
  Future<List<Checkpoint>> checkpointsOf(int seriesId, String sessionToken) =>
      _list(
        '/api/v1/series/$seriesId/checkpoints',
        sessionToken,
        checkpointFrom,
      );

  /// The tags of library [libraryId]'s books, each once, to filter its series by.
  Future<List<String>> libraryTags(int libraryId, String sessionToken) =>
      _list('/api/v1/libraries/$libraryId/tags', sessionToken, _text);

  /// The authors of library [libraryId]'s books, a name each and each once, to filter its series
  /// by.
  Future<List<String>> libraryAuthors(int libraryId, String sessionToken) =>
      _list('/api/v1/libraries/$libraryId/authors', sessionToken, _text);

  static String _text(Object? entry) => switch (entry) {
    final String text => text,
    _ => throw const FormatException('Not a text.'),
  };

  /// The `finished` the server takes for [read]; none for every book or series.
  static String? _finished(ReadFilter read) => switch (read) {
    ReadFilter.all => null,
    ReadFilter.unfinished => 'false',
    ReadFilter.finished => 'true',
  };

  /// [path] with [parameters] as its query string; [path] alone without any.
  static String _withQuery(String path, Map<String, String> parameters) =>
      parameters.isEmpty
      ? path
      : Uri(path: path, queryParameters: parameters).toString();

  /// The series and the books [query]'s words find, at most 50 of each, best first: a series whose
  /// name holds them, or one of whose books holds them in its title, authors or tags; then the
  /// other books holding them. Refused with `invalid_request` for a query of no or more than 200
  /// characters once trimmed.
  Future<SearchResults> search(String query, String sessionToken) async {
    final json = await _client.getJson(
      _withQuery('/api/v1/search', {'query': query}),
      bearer: sessionToken,
    );
    if (json case {
      'series': final List<Object?> series,
      'books': final List<Object?> books,
    }) {
      return SearchResults(
        series: [for (final one in series) seriesFrom(one)],
        books: [for (final one in books) bookFrom(one)],
      );
    }
    throw const FormatException('Not a search answer.');
  }

  /// The books the signed-in user started and hasn't finished, the most recently read first, each
  /// with its series' name.
  Future<List<Book>> startedBooks(String sessionToken) =>
      _list('/api/v1/books/started', sessionToken, bookFrom);

  /// The series on the signed-in user's plan to read that are in a library, the last added first,
  /// each with the libraries it is in.
  Future<List<Series>> plannedSeries(String sessionToken) =>
      _list('/api/v1/series/planned', sessionToken, seriesFrom);

  /// Puts the series [seriesId] on the signed-in user's plan to read when [planned], else takes it
  /// off; either is fine when it already is.
  Future<void> setPlanned(
    int seriesId,
    String sessionToken, {
    required bool planned,
  }) async {
    final path = '/api/v1/series/$seriesId/planned';
    if (planned) {
      await _client.putJson(path, bearer: sessionToken);
    } else {
      await _client.deleteJson(path, bearer: sessionToken);
    }
  }

  /// Gives the series [seriesId] the signed-in user's [score], 1 to 10, or takes theirs off when it
  /// is null, either fine when it already is; answers the series' scores as the server then has
  /// them.
  Future<SeriesScores> setMyScore(
    int seriesId,
    String sessionToken, {
    required int? score,
  }) async {
    final path = '/api/v1/series/$seriesId/my_score';
    return scoresFrom(
      score == null
          ? await _client.deleteJson(path, bearer: sessionToken)
          : await _client.putJson(
              path,
              body: {'score': score},
              bearer: sessionToken,
            ),
    );
  }

  /// The series of the book [bookId], the mode the signed-in user reads it in, their progress in
  /// it, its details — title, authors, description, tags and numbers, and which an admin set by
  /// hand — and its file: its name, format, size and length.
  Future<BookDetails> book(int bookId, String sessionToken) async =>
      bookDetailsFrom(await bookAnswer(bookId, sessionToken));

  /// The book [bookId]'s own answer as the server sent it, for a caller that keeps it; [book]
  /// reads it.
  Future<Object?> bookAnswer(int bookId, String sessionToken) =>
      _client.getJson('/api/v1/books/$bookId', bearer: sessionToken);

  /// Changes the signed-in user's progress in the book [bookId] — their [place], and whether they
  /// [finished] it; what is null stays as it is — and answers it as the server stored it. With
  /// [readAt], the moment the place was reached, the server keeps a place reached later instead. A
  /// finish joins the user's statistics on the day it is [utcOffset] minutes from UTC; [restarted]
  /// says the book was started again since the finish before, which the server may not know.
  Future<Progress> saveProgress(
    int bookId,
    String sessionToken, {
    Place? place,
    bool? finished,
    DateTime? readAt,
    int? utcOffset,
    bool restarted = false,
  }) async {
    assert(readAt == null || place != null, 'read_at goes with a place');
    return progressFrom(
      await _client.patchJson(
        '/api/v1/books/$bookId/progress',
        body: {
          if (place != null) ...{
            'position': place.position,
            'total': place.total,
          },
          'finished': ?finished,
          if (readAt != null) 'read_at': readAt.millisecondsSinceEpoch ~/ 1000,
          'utc_offset': ?utcOffset,
          if (restarted) 'restarted': true,
        },
        bearer: sessionToken,
      ),
    );
  }

  /// Makes [mode] the one the signed-in user reads every book of the series [seriesId] in.
  Future<void> setReadingMode(
    int seriesId,
    ReadingMode mode,
    String sessionToken,
  ) async {
    await _client.putJson(
      '/api/v1/series/$seriesId/reading_mode',
      body: {'mode': mode.name},
      bearer: sessionToken,
    );
  }

  /// Makes [mode] the one the signed-in user reads the series of library [libraryId] in, unless
  /// they chose one for a series; null takes their mode off the library.
  Future<void> setLibraryMode(
    int libraryId,
    ReadingMode? mode,
    String sessionToken,
  ) async {
    final path = '/api/v1/libraries/$libraryId/reading_mode';
    if (mode == null) {
      await _client.deleteJson(path, bearer: sessionToken);
    } else {
      await _client.putJson(
        path,
        body: {'mode': mode.name},
        bearer: sessionToken,
      );
    }
  }

  /// The pages of a CBZ or image-folder book, in reading order.
  Future<List<BookPage>> pagesOf(int bookId, String sessionToken) async =>
      pagesFrom(await pagesAnswer(bookId, sessionToken));

  /// The book [bookId]'s page list as the server sent it, for a caller that keeps it; [pagesOf]
  /// reads it.
  Future<Object?> pagesAnswer(int bookId, String sessionToken) =>
      _client.getJson('/api/v1/books/$bookId/pages', bearer: sessionToken);

  /// The chapters added to the book [bookId] by hand, in page order. A server older than chapters
  /// answers 404.
  Future<List<Chapter>> chaptersOf(int bookId, String sessionToken) =>
      _list('/api/v1/books/$bookId/chapters', sessionToken, chapterFrom);

  /// The tracks of the audio book [bookId] in play order, and the chapters its files mark. Any
  /// other book answers 404.
  Future<BookTracks> tracksOf(int bookId, String sessionToken) async =>
      bookTracksFrom(await tracksAnswer(bookId, sessionToken));

  /// The audio book [bookId]'s track list as the server sent it, for a caller that keeps it;
  /// [tracksOf] reads it.
  Future<Object?> tracksAnswer(int bookId, String sessionToken) =>
      _client.getJson('/api/v1/books/$bookId/tracks', bearer: sessionToken);

  Future<List<T>> _list<T>(
    String path,
    String sessionToken,
    T Function(Object? entry) read,
  ) async {
    final json = await _client.getJson(path, bearer: sessionToken);
    if (json is! List<Object?>) {
      throw FormatException('Not a list: $path');
    }
    return [for (final entry in json) read(entry)];
  }
}
