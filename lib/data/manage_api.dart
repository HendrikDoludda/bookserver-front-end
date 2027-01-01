import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/browse_api.dart'
    show Chapter, Checkpoint, chapterFrom, checkpointFrom;
import 'package:bookserver/data/library_type.dart';

/// A library as an admin manages it.
class ManagedLibrary {
  const ManagedLibrary({
    required this.id,
    required this.name,
    required this.type,
    required this.description,
    required this.seriesCount,
    this.sensitive,
    this.adultMetadata = false,
    this.metadataProvider,
  });

  final int id;
  final String name;
  final LibraryType type;
  final String? description;

  /// How many series it holds; null for a library of another module than books, which holds none.
  final int? seriesCount;

  /// None of its series is ever looked up online; null from a server from before the flag, which
  /// would ignore a change of it, so the form offers none.
  final bool? sensitive;

  /// Online lookups of its series also find entries the source marks as adult.
  final bool adultMetadata;

  /// The server's name of the online source its series are looked up through: the one an admin
  /// chose, else its type's default; null for a type no source covers, and from a server from
  /// before the choice.
  final String? metadataProvider;
}

/// A series as an admin manages it.
class ManagedSeries {
  const ManagedSeries({
    required this.id,
    required this.name,
    required this.description,
    required this.startYear,
    required this.endYear,
    required this.bookCount,
    required this.libraryIds,
    required this.foldedName,
  });

  final int id;
  final String name;
  final String? description;
  final int? startYear;
  final int? endYear;
  final int bookCount;

  /// The libraries the series is in; empty for one in no library yet.
  final List<int> libraryIds;

  /// The name as the server folds it to sort by — lowercased, its accents dropped; from a server
  /// from before folded names, the name lowercased.
  final String foldedName;

  /// Whether the name contains [text], trimmed, ignoring case and, through [foldedName], accents:
  /// "pokemon" and "poké" both find "Pokémon".
  bool nameContains(String text) {
    final typed = text.trim().toLowerCase();
    return foldedName.contains(typed) || name.toLowerCase().contains(typed);
  }
}

/// A folder the server scans, as an admin manages it.
class ManagedDirectory {
  const ManagedDirectory({
    required this.id,
    required this.path,
    required this.libraryId,
    this.libraryType,
    this.scanned = true,
  });

  final int id;

  /// Its full path on the server.
  final String path;

  /// The library its series join; null for none.
  final int? libraryId;

  /// That library's type; null for none, or from a server from before the field.
  final LibraryType? libraryType;

  /// Whether the server scans it for books. One it doesn't holds media files for another server,
  /// such as a Plex library's folder, which admins upload into.
  final bool scanned;
}

/// An online source the server can look series up through, as an admin picks one.
class MetadataProvider {
  const MetadataProvider({
    required this.name,
    required this.libraryTypes,
    required this.needsKey,
    required this.keySet,
  });

  /// The server's name for it, such as `anilist`.
  final String name;

  /// The library types whose series it may describe.
  final List<LibraryType> libraryTypes;

  /// It answers only with the admin's own key, and whether one is set.
  final bool needsKey;
  final bool keySet;
}

/// Where the contact the online sources are told comes from.
enum ContactSource {
  /// An admin set it in the app.
  app,

  /// The server's start-up setting.
  server,
}

/// The contact Open Library and Wikimedia are told whoever runs the server is reached at, and
/// where it comes from.
class MetadataContact {
  const MetadataContact({required this.contact, required this.from});

  /// An email address or website.
  final String contact;
  final ContactSource from;
}

/// Where the mail settings in effect come from.
enum EmailSource {
  /// An admin set them in the app.
  app,

  /// The server's start-up `SMTP_*` settings.
  server,
}

/// How the server's connection to its mail server is encrypted; each by the server's name for it.
enum SmtpEncryption {
  /// Unencrypted at first, then encrypted before the login: usually port 587.
  starttls,

  /// Encrypted from the start: usually port 465.
  implicit,

  /// Never encrypted, so the server refuses a login with it: a mail server on the same network.
  none,
}

/// The mail settings in effect, as an admin sees them: never the password, only whether one is
/// set. Every field but [passwordSet] and [appUnreadable] is null while mail is off.
class EmailSettings {
  const EmailSettings({
    required this.source,
    required this.host,
    required this.port,
    required this.encryption,
    required this.username,
    required this.passwordSet,
    required this.senderAddress,
    required this.senderName,
    required this.appUnreadable,
  });

  /// Null while mail is off.
  final EmailSource? source;
  final String? host;
  final int? port;
  final SmtpEncryption? encryption;

  /// Null without a login.
  final String? username;
  final bool passwordSet;
  final String? senderAddress;
  final String? senderName;

  /// Settings set in the app are kept, but their password no longer opens, as after the server's
  /// secrets were replaced: they are not in effect until set again.
  final bool appUnreadable;
}

/// What a series' online source found: the source asked, every source the series may be looked up
/// through — its own first — and the entries, best first.
class MetadataCandidates {
  const MetadataCandidates({
    required this.provider,
    required this.providers,
    required this.candidates,
  });

  final String provider;
  final List<String> providers;
  final List<MetadataCandidate> candidates;
}

/// An entry a series' online source found for it, as an admin picks one.
class MetadataCandidate {
  const MetadataCandidate({
    required this.externalId,
    required this.title,
    required this.alternativeTitles,
    required this.startYear,
    required this.endYear,
    required this.description,
    required this.coverUrl,
    required this.authors,
    required this.tags,
    required this.exactMatch,
  });

  /// The source's own id of the entry.
  final String externalId;
  final String title;

  /// Its other titles: other languages and scripts, and synonyms.
  final List<String> alternativeTitles;
  final int? startYear;
  final int? endYear;

  /// Plain text.
  final String? description;

  /// Its cover's address on the source's image host; null for none.
  final String? coverUrl;
  final List<String> authors;
  final List<String> tags;

  /// Its title, or one of its other titles, is exactly what was searched for.
  final bool exactMatch;
}

/// The language every other one translates: its texts come with the server, which refuses to
/// change them.
// The server's `SOURCE_LOCALE`, in its `translation_seed.rs`.
const sourceLanguage = 'en';

/// A language as an admin manages it: offered or not, and how many of the English texts it has a
/// text of its own for.
class ManagedLanguage {
  const ManagedLanguage({
    required this.code,
    required this.displayName,
    required this.icon,
    required this.isDefault,
    required this.enabled,
    required this.sortOrder,
    required this.translated,
    required this.total,
  });

  /// Such as `de` or `pt-BR`.
  final String code;

  /// The language's name in itself: `Deutsch`, not `German`.
  final String displayName;

  /// An emoji the admin chose for it, if any.
  final String? icon;

  /// Shown when nothing else picks a language; the default is always offered.
  final bool isDefault;

  /// Offered: people can choose it in their settings, and devices set to it show it.
  final bool enabled;

  /// Where it stands in the lists of languages, smallest first.
  final int sortOrder;

  /// The English texts it has a text of its own for, of [total].
  final int translated;
  final int total;

  /// Whether it is [sourceLanguage], whose texts can't be changed here.
  bool get isSource => code == sourceLanguage;
}

/// A key as the translation editor shows it for one language.
class LanguageText {
  const LanguageText({
    required this.namespace,
    required this.name,
    required this.english,
    required this.hint,
    required this.text,
  });

  final String namespace;

  /// As the catalog names it: `author`, or a count text's form, such as `book_count.few`.
  final String name;

  /// Null for a count form English doesn't use, such as `few`: English's `other` stands in for it.
  final String? english;

  /// What the key is for, where the English text alone doesn't say.
  final String? hint;

  /// The language's own text; null while it has none, and the app shows the English one.
  final String? text;
}

/// A new value for a field that can be empty: `Change(null)` clears it, and no `Change` at all
/// leaves it as it is.
final class Change<T> {
  const Change(this.value);

  final T value;
}

/// What an admin changes on the server: libraries, which series they hold, series, books' details,
/// the covers both show, the folders the server scans, a series' details from its online source,
/// the languages with their texts, and the mail settings.
class ManageApi {
  ManageApi(this._client);

  // Past the server's worst case for a call that asks the series' online source: 10 s waiting
  // for the source's turn, then 20 s for its answer.
  static const sourceTimeout = Duration(seconds: 35);

  // Past the server's 30 s for the whole test mail.
  static const testMailTimeout = Duration(seconds: 35);

  final ApiClient _client;

  Future<List<ManagedLibrary>> libraries(String sessionToken) =>
      _list('/api/v1/libraries', sessionToken, _library);

  /// Creates a library, holding no series yet, and answers it.
  Future<ManagedLibrary> createLibrary(
    String sessionToken, {
    required String name,
    required LibraryType type,
    String? description,
  }) async => _library(
    await _client.postJson(
      '/api/v1/libraries',
      body: {
        'name': name,
        'library_type': type.name,
        'description': description,
      },
      bearer: sessionToken,
    ),
  );

  /// Changes the fields given; the others stay as they are.
  Future<void> changeLibrary(
    String sessionToken,
    int libraryId, {
    String? name,
    LibraryType? type,
    Change<String?>? description,
    bool? sensitive,
    bool? adultMetadata,
    String? metadataProvider,
  }) async {
    await _client.patchJson(
      '/api/v1/libraries/$libraryId',
      body: {
        'name': ?name,
        'library_type': ?type?.name,
        // A `Change(null)` sends null, which clears the description.
        if (description != null) 'description': description.value,
        'is_sensitive': ?sensitive,
        'adult_metadata': ?adultMetadata,
        'metadata_provider': ?metadataProvider,
      },
      bearer: sessionToken,
    );
  }

  /// Starts the server's pass over the library's series in the background: each never matched to
  /// an entry of its online source gets the one entry whose title matches its name, filling only
  /// what it lacks. Refused with `metadata_scan_in_progress` while a pass runs, `sensitive_item`
  /// for a sensitive library, and `no_metadata_provider` for one of a type no source covers.
  Future<void> fetchLibraryMetadata(String sessionToken, int libraryId) async {
    await _client.postJson(
      '/api/v1/libraries/$libraryId/metadata/scan',
      bearer: sessionToken,
    );
  }

  /// Starts the server's re-match of the library's series in the background: each whose entry no
  /// admin chose is looked up afresh, and its one matching entry replaces its details, not its
  /// cover. Refused as [fetchLibraryMetadata] is.
  Future<void> rematchLibraryMetadata(
    String sessionToken,
    int libraryId,
  ) async {
    await _client.postJson(
      '/api/v1/libraries/$libraryId/metadata/rematch',
      bearer: sessionToken,
    );
  }

  /// Deletes the library; its series and books stay.
  Future<void> deleteLibrary(String sessionToken, int libraryId) async {
    await _client.deleteJson(
      '/api/v1/libraries/$libraryId',
      bearer: sessionToken,
    );
  }

  /// Every series by name, each with the libraries it is in.
  Future<List<ManagedSeries>> allSeries(String sessionToken) =>
      _list('/api/v1/series', sessionToken, _series);

  /// Puts the series into the library; one already there stays as it is.
  Future<void> addSeries(
    String sessionToken,
    int libraryId,
    int seriesId,
  ) async {
    await _client.putJson(
      '/api/v1/libraries/$libraryId/series/$seriesId',
      bearer: sessionToken,
    );
  }

  /// Takes the series out of the library; the series and its books stay.
  Future<void> removeSeries(
    String sessionToken,
    int libraryId,
    int seriesId,
  ) async {
    await _client.deleteJson(
      '/api/v1/libraries/$libraryId/series/$seriesId',
      bearer: sessionToken,
    );
  }

  /// Changes the fields given; the others stay as they are.
  Future<void> changeSeries(
    String sessionToken,
    int seriesId, {
    String? name,
    Change<String?>? description,
    Change<int?>? startYear,
    Change<int?>? endYear,
    bool? sensitive,
  }) async {
    await _client.patchJson(
      '/api/v1/series/$seriesId',
      body: {
        'name': ?name,
        // A `Change(null)` sends null, which clears the field.
        if (description != null) 'description': description.value,
        if (startYear != null) 'start_release_year': startYear.value,
        if (endYear != null) 'end_release_year': endYear.value,
        'is_sensitive': ?sensitive,
      },
      bearer: sessionToken,
    );
  }

  /// Changes the fields given and marks them set by hand, so no scan or online source changes them;
  /// a `Change(null)` empties a field, which hands it back to them. The others stay as they are.
  /// Refused with `invalid_book_details` for a value past the server's limits.
  Future<void> changeBook(
    String sessionToken,
    int bookId, {
    Change<String?>? displayTitle,
    Change<List<String>?>? authors,
    Change<String?>? description,
    Change<List<String>?>? tags,
    Change<int?>? volume,
    Change<num?>? chapter,
  }) async {
    await _client.patchJson(
      '/api/v1/books/$bookId',
      body: {
        if (displayTitle != null) 'display_title': displayTitle.value,
        if (authors != null) 'authors': authors.value,
        if (description != null) 'description': description.value,
        if (tags != null) 'tags': tags.value,
        if (volume != null) 'volume_number': volume.value,
        if (chapter != null) 'chapter_number': chapter.value,
      },
      bearer: sessionToken,
    );
  }

  /// Deletes a series without books; one with books is refused with `series_not_empty`.
  Future<void> deleteSeries(String sessionToken, int seriesId) async {
    await _client.deleteJson('/api/v1/series/$seriesId', bearer: sessionToken);
  }

  /// Adds a chapter called [name] to the book [bookId], starting on [page], counted from 0; answers
  /// it. Refused with `invalid_name` for a name not 1 to 200 characters, and `invalid_chapter_page`
  /// for a page the book doesn't have.
  Future<Chapter> addChapter(
    String sessionToken,
    int bookId, {
    required String name,
    required int page,
  }) async => chapterFrom(
    await _client.postJson(
      '/api/v1/books/$bookId/chapters',
      body: {'name': name, 'page': page},
      bearer: sessionToken,
    ),
  );

  /// Gives the chapter [chapterId] the name [name] and the page [page]; answers it. Refused as
  /// [addChapter] is.
  Future<Chapter> changeChapter(
    String sessionToken,
    int chapterId, {
    required String name,
    required int page,
  }) async => chapterFrom(
    await _client.patchJson(
      '/api/v1/chapters/$chapterId',
      body: {'name': name, 'page': page},
      bearer: sessionToken,
    ),
  );

  Future<void> removeChapter(String sessionToken, int chapterId) async {
    await _client.deleteJson(
      '/api/v1/chapters/$chapterId',
      bearer: sessionToken,
    );
  }

  /// Adds a checkpoint called [name] to the book [bookId], with [description] or none, at
  /// [position] — of [total], a flowing EPUB's blocks, or without one a page counted from 0 — under
  /// the arc [parentId], or none; answers it. Refused with `invalid_name`,
  /// `invalid_checkpoint_description`, `invalid_checkpoint_position` or `invalid_checkpoint_parent`.
  Future<Checkpoint> addCheckpoint(
    String sessionToken,
    int bookId, {
    required String name,
    required String? description,
    required int position,
    int? total,
    int? parentId,
  }) async => checkpointFrom(
    await _client.postJson(
      '/api/v1/books/$bookId/checkpoints',
      body: {
        'name': name,
        'description': ?description,
        'position': position,
        'total': ?total,
        'parent_id': ?parentId,
      },
      bearer: sessionToken,
    ),
  );

  /// Gives the checkpoint [checkpointId] the [name], the [description] and the arc [parentId] —
  /// null for none — and, given, the page [page], counted from 0; answers it. Refused as
  /// [addCheckpoint] is.
  Future<Checkpoint> changeCheckpoint(
    String sessionToken,
    int checkpointId, {
    required String name,
    required String? description,
    required int? parentId,
    int? page,
  }) async => checkpointFrom(
    await _client.patchJson(
      '/api/v1/checkpoints/$checkpointId',
      body: {
        'name': name,
        'description': description,
        'parent_id': parentId,
        'position': ?page,
      },
      bearer: sessionToken,
    ),
  );

  /// Removes the checkpoint [checkpointId], and with an arc its sub-arcs.
  Future<void> removeCheckpoint(String sessionToken, int checkpointId) async {
    await _client.deleteJson(
      '/api/v1/checkpoints/$checkpointId',
      bearer: sessionToken,
    );
  }

  /// Merges series [seriesId] into series [intoId]: its books, libraries and reading modes move
  /// there, and it is deleted. Merging a series into itself is refused with `invalid_request`.
  Future<void> mergeSeries(
    String sessionToken,
    int intoId,
    int seriesId,
  ) async {
    await _client.postJson(
      '/api/v1/series/$intoId/merges',
      body: {'series_id': seriesId},
      bearer: sessionToken,
    );
  }

  /// The series shows the cover of [bookId], one of its books; one without a cover is refused.
  Future<void> chooseSeriesCover(
    String sessionToken,
    int seriesId,
    int bookId,
  ) async {
    await _client.putJson(
      '/api/v1/series/$seriesId/cover',
      body: {'book_id': bookId},
      bearer: sessionToken,
    );
  }

  /// The series shows its automatic cover again: its first book's.
  Future<void> resetSeriesCover(String sessionToken, int seriesId) async {
    await _client.deleteJson(
      '/api/v1/series/$seriesId/cover',
      bearer: sessionToken,
    );
  }

  /// The library shows the cover [seriesId], one of its series, shows now; the library keeps that
  /// picture when the series' cover changes later.
  Future<void> chooseLibraryCover(
    String sessionToken,
    int libraryId,
    int seriesId,
  ) async {
    await _client.putJson(
      '/api/v1/libraries/$libraryId/cover',
      body: {'series_id': seriesId},
      bearer: sessionToken,
    );
  }

  /// The library shows its automatic cover again: its first series'.
  Future<void> resetLibraryCover(String sessionToken, int libraryId) async {
    await _client.deleteJson(
      '/api/v1/libraries/$libraryId/cover',
      bearer: sessionToken,
    );
  }

  /// Every online source the server can look series up through, the most specialised first. A
  /// server from before the choice answers `not_found`.
  Future<List<MetadataProvider>> metadataProviders(String sessionToken) =>
      _list('/api/v1/metadata/providers', sessionToken, _provider);

  /// Sets [key] as the key the online source [provider] answers with, in place of any before; the
  /// server keeps it sealed and never answers it. Refused with `invalid_provider_key` for one that
  /// isn't 1 to 1000 printable ASCII characters once trimmed, and `not_found` for a source that
  /// takes no key.
  Future<void> setProviderKey(
    String sessionToken,
    String provider,
    String key,
  ) async {
    await _client.putJson(
      '/api/v1/metadata/providers/${Uri.encodeComponent(provider)}/key',
      body: {'key': key},
      bearer: sessionToken,
    );
  }

  /// Removes the key of the online source [provider], if it has one; its lookups are refused until
  /// a new one is set. Refused with `not_found` for a source that takes no key.
  Future<void> removeProviderKey(String sessionToken, String provider) async {
    await _client.deleteJson(
      '/api/v1/metadata/providers/${Uri.encodeComponent(provider)}/key',
      bearer: sessionToken,
    );
  }

  /// The contact Open Library and Wikimedia are told, and where it comes from; null without one.
  /// A server from before the contact could be set in the app answers `not_found`.
  Future<MetadataContact?> metadataContact(String sessionToken) async =>
      _contact(
        await _client.getJson('/api/v1/metadata/contact', bearer: sessionToken),
      );

  /// Sets [contact] as the one the app gives, in place of any before and over the server's
  /// start-up setting. Refused with `invalid_metadata_contact` for one that isn't 1 to 200
  /// printable ASCII characters once trimmed.
  Future<void> setMetadataContact(String sessionToken, String contact) async {
    await _client.putJson(
      '/api/v1/metadata/contact',
      body: {'contact': contact},
      bearer: sessionToken,
    );
  }

  /// Removes the contact set in the app, if there is one: the server's start-up setting counts
  /// again.
  Future<void> removeMetadataContact(String sessionToken) async {
    await _client.deleteJson('/api/v1/metadata/contact', bearer: sessionToken);
  }

  /// The mail settings in effect and where they come from. A server from before they could be set
  /// in the app answers `not_found`.
  Future<EmailSettings> emailSettings(String sessionToken) async =>
      _emailSettings(
        await _client.getJson('/api/v1/email/settings', bearer: sessionToken),
      );

  /// Sets the mail settings the app gives, in place of any before and over the start-up ones; the
  /// server mails through them from the next request on. A [password] left out keeps the one set
  /// in the app before. Refused with the key of the first field that doesn't pass the server's
  /// check: `invalid_smtp_host`, `invalid_smtp_port`, `invalid_sender_address`,
  /// `invalid_sender_name`, `invalid_smtp_login`, `invalid_smtp_password`, `smtp_password_missing`
  /// or `plaintext_smtp_login`.
  Future<void> setEmailSettings(
    String sessionToken, {
    required String host,
    required int port,
    required SmtpEncryption encryption,
    required String? username,
    String? password,
    required String senderAddress,
    required String senderName,
  }) async {
    await _client.putJson(
      '/api/v1/email/settings',
      body: {
        'host': host,
        'port': port,
        'tls': encryption.name,
        'username': username,
        'password': ?password,
        'from_address': senderAddress,
        'from_name': senderName,
      },
      bearer: sessionToken,
    );
  }

  /// Removes the mail settings set in the app, if there are any: the start-up ones count again.
  Future<void> removeEmailSettings(String sessionToken) async {
    await _client.deleteJson('/api/v1/email/settings', bearer: sessionToken);
  }

  /// Sends a test mail to the signed-in admin's own address through the settings in effect, and
  /// answers once it went out. Refused with `email_not_configured` while mail is off,
  /// `test_mail_too_soon` past three in quick succession, then one a minute, and
  /// `smtp_connect_failed`, `smtp_tls_failed`, `smtp_login_failed` or `smtp_send_failed` for the
  /// step that failed.
  Future<void> sendTestMail(String sessionToken) async {
    await _client
        .withTimeout(testMailTimeout)
        .postJson('/api/v1/email/test_mails', bearer: sessionToken);
  }

  /// What [provider] — the series' own source when null — finds for [query] — the series' name
  /// when null. Refused with `sensitive_item` or `no_metadata_provider` for a series that is never
  /// looked up online, `invalid_metadata_provider` for a source the series may not use,
  /// `provider_key_missing` for one without its key, `invalid_query` for a query of no or over 200
  /// characters, and `provider_rate_limited`, `provider_unavailable` or `provider_key_refused`
  /// while the source can't be asked.
  Future<MetadataCandidates> metadataCandidates(
    String sessionToken,
    int seriesId, {
    String? query,
    String? provider,
  }) async {
    final parameters = {'query': ?query, 'provider': ?provider};
    final path = Uri(
      path: '/api/v1/series/$seriesId/metadata/candidates',
      // An empty map would still write the `?`.
      queryParameters: parameters.isEmpty ? null : parameters,
    ).toString();
    final answer = await _client
        .withTimeout(sourceTimeout)
        .getJson(path, bearer: sessionToken);
    return switch (answer) {
      {
        'provider': final String asked,
        'candidates': final List<Object?> candidates,
      } =>
        MetadataCandidates(
          provider: asked,
          // A server from before the choice names only the series' own source.
          providers: switch (answer) {
            {'providers': final List<Object?> providers} => _texts(providers),
            {'providers': _} => throw const FormatException('Not sources.'),
            _ => [asked],
          },
          candidates: [
            for (final candidate in candidates) _candidate(candidate),
          ],
        ),
      _ => throw const FormatException('Not a list of candidates.'),
    };
  }

  /// Matches the series to the entry [externalId] of [provider] — its own source when null: every
  /// detail the entry has replaces the series' and its books', and its cover becomes the series'
  /// cover.
  Future<void> chooseMetadataSource(
    String sessionToken,
    int seriesId,
    String externalId, {
    String? provider,
  }) async {
    await _client
        .withTimeout(sourceTimeout)
        .putJson(
          '/api/v1/series/$seriesId/metadata_source',
          body: {'external_id': externalId, 'provider': ?provider},
          bearer: sessionToken,
        );
  }

  /// The folders added to the server, by path.
  Future<List<ManagedDirectory>> directories(String sessionToken) =>
      _list('/api/v1/directories', sessionToken, _directory);

  /// Adds the folder at [path], a full path on the server, and answers it; the server then scans
  /// it in the background, unless [scanned] is false. With [libraryType], a new library of that
  /// type receives its series, named [libraryName] or, without one, after the folder; a folder that
  /// isn't scanned takes none, refused with `invalid_request`. With [libraryId] in its place, the
  /// folder goes to that library of reports, refused with `library_has_directories` if it has one.
  Future<ManagedDirectory> addDirectory(
    String sessionToken, {
    required String path,
    bool scanned = true,
    LibraryType? libraryType,
    String? libraryName,
    int? libraryId,
  }) async => _directory(
    await _client.postJson(
      '/api/v1/directories',
      body: {
        'path': path,
        'scanned': scanned,
        'create_library': libraryType != null,
        'library_type': ?libraryType?.name,
        'library_name': ?libraryName,
        'library_id': ?libraryId,
      },
      bearer: sessionToken,
    ),
  );

  /// Removes the folder: its books leave the catalog, with the series left without books; its
  /// library and the files stay.
  Future<void> removeDirectory(String sessionToken, int directoryId) async {
    await _client.deleteJson(
      '/api/v1/directories/$directoryId',
      bearer: sessionToken,
    );
  }

  /// Every language, offered or not, in the server's order.
  Future<List<ManagedLanguage>> languages(String sessionToken) =>
      _list('/api/v1/locales/managed', sessionToken, _language);

  /// Adds the language [code], not offered yet and last in the order, and answers it. Refused with
  /// `invalid_language_code` for a code not shaped like `de` or `pt-BR`, `language_taken` for one
  /// the server has, `invalid_name` for a name not 1 to 200 characters, and `invalid_icon` for an
  /// icon not 1 to 32.
  Future<ManagedLanguage> addLanguage(
    String sessionToken, {
    required String code,
    required String displayName,
    String? icon,
  }) async => _language(
    await _client.postJson(
      '/api/v1/locales',
      body: {'code': code, 'display_name': displayName, 'icon': ?icon},
      bearer: sessionToken,
    ),
  );

  /// Changes the fields given and answers the language; [makeDefault] moves the default to it.
  /// Refused as [addLanguage] is, and with `default_language_disabled` for a default not offered.
  Future<ManagedLanguage> changeLanguage(
    String sessionToken,
    String code, {
    String? displayName,
    Change<String?>? icon,
    bool? enabled,
    bool makeDefault = false,
    int? sortOrder,
  }) async => _language(
    await _client.patchJson(
      '/api/v1/locales/${Uri.encodeComponent(code)}',
      body: {
        'display_name': ?displayName,
        // A `Change(null)` sends null, which clears the icon.
        if (icon != null) 'icon': icon.value,
        'enabled': ?enabled,
        // The server takes only true: the default moves by naming its new language.
        if (makeDefault) 'is_default': true,
        'sort_order': ?sortOrder,
      },
      bearer: sessionToken,
    ),
  );

  /// Every key of the language [code], by namespace and name: frontend and email texts alike.
  Future<List<LanguageText>> languageTexts(String sessionToken, String code) =>
      _list(
        '/api/v1/locales/${Uri.encodeComponent(code)}/texts',
        sessionToken,
        _languageText,
      );

  /// Saves [text] as the language's text of [name] in [namespace], and answers the key; a count
  /// form English doesn't use gets its key. Refused with `placeholder_mismatch` for a text without
  /// its English text's placeholders, `source_language_read_only` for English, and `not_found` for
  /// a key the server doesn't have.
  Future<LanguageText> saveText(
    String sessionToken,
    String code,
    String namespace,
    String name,
    String text,
  ) async => _languageText(
    await _client.putJson(
      _textPath(code, namespace, name),
      body: {'text': text},
      bearer: sessionToken,
    ),
  );

  /// Removes the language's text of [name] in [namespace], and answers the key as it is now: a
  /// language that comes with the server has its own text back.
  Future<LanguageText> removeText(
    String sessionToken,
    String code,
    String namespace,
    String name,
  ) async => _languageText(
    await _client.deleteJson(
      _textPath(code, namespace, name),
      bearer: sessionToken,
    ),
  );

  static String _textPath(String code, String namespace, String name) =>
      '/api/v1/locales/${Uri.encodeComponent(code)}/texts/'
      '${Uri.encodeComponent(namespace)}/${Uri.encodeComponent(name)}';

  static ManagedLanguage _language(Object? json) => switch (json) {
    {
      'code': final String code,
      'display_name': final String displayName,
      'icon': final String? icon,
      'is_default': final bool isDefault,
      'enabled': final bool enabled,
      'sort_order': final int sortOrder,
      'translated': final int translated,
      'total': final int total,
    } =>
      ManagedLanguage(
        code: code,
        displayName: displayName,
        icon: icon,
        isDefault: isDefault,
        enabled: enabled,
        sortOrder: sortOrder,
        translated: translated,
        total: total,
      ),
    _ => throw const FormatException('Not a language.'),
  };

  static LanguageText _languageText(Object? json) => switch (json) {
    {
      'namespace': final String namespace,
      'name': final String name,
      'english': final String? english,
      'hint': final String? hint,
      'text': final String? text,
    } =>
      LanguageText(
        namespace: namespace,
        name: name,
        english: english,
        hint: hint,
        text: text,
      ),
    _ => throw const FormatException('Not a text.'),
  };

  static ManagedDirectory _directory(Object? json) => switch (json) {
    {
      'id': final int id,
      'path': final String path,
      'library_id': final int? libraryId,
      'scanned': final bool scanned,
    } =>
      ManagedDirectory(
        id: id,
        path: path,
        libraryId: libraryId,
        libraryType: switch (json) {
          {'library_type': final String type} => LibraryType.fromServer(type),
          _ => null,
        },
        scanned: scanned,
      ),
    _ => throw const FormatException('Not a folder.'),
  };

  static ManagedLibrary _library(Object? json) => switch (json) {
    {
      'id': final int id,
      'name': final String name,
      'library_type': final String type,
      'description': final String? description,
    } =>
      ManagedLibrary(
        id: id,
        name: name,
        type: LibraryType.fromServer(type),
        description: description,
        seriesCount: switch (json) {
          {'series_count': final int count} => count,
          _ => null,
        },
        sensitive: switch (json) {
          {'is_sensitive': final bool on} => on,
          _ => null,
        },
        // A server from before online lookups doesn't send it.
        adultMetadata: switch (json) {
          {'adult_metadata': final bool on} => on,
          _ => false,
        },
        metadataProvider: switch (json) {
          {'metadata_provider': final String provider} => provider,
          _ => null,
        },
      ),
    _ => throw const FormatException('Not a library.'),
  };

  static MetadataProvider _provider(Object? json) => switch (json) {
    {
      'name': final String name,
      'library_types': final List<Object?> types,
      'needs_key': final bool needsKey,
      'key_set': final bool keySet,
    } =>
      MetadataProvider(
        name: name,
        libraryTypes: [
          for (final type in _texts(types)) LibraryType.fromServer(type),
        ],
        needsKey: needsKey,
        keySet: keySet,
      ),
    _ => throw const FormatException('Not an online source.'),
  };

  static MetadataContact? _contact(Object? json) => switch (json) {
    {'contact': null, 'from': null} => null,
    {'contact': final String contact, 'from': 'app'} => MetadataContact(
      contact: contact,
      from: ContactSource.app,
    ),
    {'contact': final String contact, 'from': 'server'} => MetadataContact(
      contact: contact,
      from: ContactSource.server,
    ),
    _ => throw const FormatException('Not a contact.'),
  };

  static EmailSettings _emailSettings(Object? json) => switch (json) {
    {
      'source': final String? source,
      'host': final String? host,
      'port': final int? port,
      'tls': final String? tls,
      'username': final String? username,
      'password_set': final bool passwordSet,
      'from_address': final String? senderAddress,
      'from_name': final String? senderName,
      'app_unreadable': final bool appUnreadable,
    } =>
      EmailSettings(
        source: source == null ? null : _named(EmailSource.values, source),
        host: host,
        port: port,
        encryption: tls == null ? null : _named(SmtpEncryption.values, tls),
        username: username,
        passwordSet: passwordSet,
        senderAddress: senderAddress,
        senderName: senderName,
        appUnreadable: appUnreadable,
      ),
    _ => throw const FormatException('Not email settings.'),
  };

  /// The one of [values] the server calls [name].
  static T _named<T extends Enum>(List<T> values, String name) =>
      values.asNameMap()[name] ??
      (throw FormatException('Not one of ${values.map((v) => v.name)}.'));

  static ManagedSeries _series(Object? json) => switch (json) {
    {
      'id': final int id,
      'name': final String name,
      'description': final String? description,
      'start_release_year': final int? startYear,
      'end_release_year': final int? endYear,
      'book_count': final int bookCount,
      'library_ids': final List<Object?> libraryIds,
    } =>
      ManagedSeries(
        id: id,
        name: name,
        description: description,
        startYear: startYear,
        endYear: endYear,
        bookCount: bookCount,
        libraryIds: [
          for (final libraryId in libraryIds)
            if (libraryId is int)
              libraryId
            else
              throw const FormatException('Not a library id.'),
        ],
        foldedName: switch (json) {
          {'folded_name': final String folded} => folded,
          _ => name.toLowerCase(),
        },
      ),
    _ => throw const FormatException('Not a series.'),
  };

  static MetadataCandidate _candidate(Object? json) => switch (json) {
    {
      'external_id': final String externalId,
      'title': final String title,
      'alternative_titles': final List<Object?> alternativeTitles,
      'start_year': final int? startYear,
      'end_year': final int? endYear,
      'description': final String? description,
      'cover_url': final String? coverUrl,
      'authors': final List<Object?> authors,
      'tags': final List<Object?> tags,
      'exact_match': final bool exactMatch,
    } =>
      MetadataCandidate(
        externalId: externalId,
        title: title,
        alternativeTitles: _texts(alternativeTitles),
        startYear: startYear,
        endYear: endYear,
        description: description,
        coverUrl: coverUrl,
        authors: _texts(authors),
        tags: _texts(tags),
        exactMatch: exactMatch,
      ),
    _ => throw const FormatException('Not a candidate.'),
  };

  static List<String> _texts(List<Object?> json) => [
    for (final text in json)
      if (text is String) text else throw const FormatException('Not a text.'),
  ];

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
