import 'dart:convert';
import 'dart:typed_data';

import 'package:bookserver/data/api_client.dart';
import 'package:bookserver/data/event_stream.dart';
import 'package:bookserver/data/presentation.dart';
import 'package:bookserver/data/report_text.dart';
import 'package:bookserver/data/word_document.dart';
import 'package:bookserver/data/workbook.dart';
import 'package:flutter/foundation.dart' show immutable;

/// What the server says of a report besides its text.
typedef ReportState = ({String title, String? file, bool fileFailed});

/// What a report's file is: a Markdown text, or a Word, Excel or PowerPoint file, which lives in its
/// file alone.
enum ReportKind {
  markdown,
  word,
  excel,
  powerpoint;

  /// Whether the server makes new ones.
  bool get startsEmpty => this != powerpoint;

  /// A server from before Word documents says nothing.
  static ReportKind fromJson(Object? json) => switch (json) {
    'word' => word,
    'excel' => excel,
    'powerpoint' => powerpoint,
    _ => markdown,
  };
}

/// Why a Word, Excel or PowerPoint file can only be read.
enum DocumentReadOnly {
  signed,
  protected,
  strict;

  /// Null for a document that can be saved; a reason this app doesn't know counts as
  /// [DocumentReadOnly.protected].
  static DocumentReadOnly? fromJson(Object? json) => switch (json) {
    null => null,
    'signed' => signed,
    'strict' => strict,
    _ => protected,
  };
}

/// A report that lives in its file alone, as it was opened.
abstract interface class OfficeDocument {
  ReportSummary get summary;

  /// Null when it can be saved.
  DocumentReadOnly? get readOnly;
}

/// A report as its library's list has it.
@immutable
class ReportSummary {
  const ReportSummary({
    required this.id,
    required this.libraryId,
    required this.title,
    required this.updatedAt,
    required this.canManage,
    this.kind = ReportKind.markdown,
    this.file,
    this.fileFailed = false,
  });

  final int id;
  final int libraryId;
  final String title;
  final DateTime updatedAt;

  /// Whether the user may rename and delete it.
  final bool canManage;

  final ReportKind kind;

  /// Its file's path inside its library's folder, `/` between the names; null while it has none.
  final String? file;

  /// Whether the server couldn't write the last edits into [file].
  final bool fileFailed;

  /// The folder [file] is in, inside its library's; empty for that one itself.
  String get folder => switch (file) {
    final file? when file.contains('/') => file.substring(
      0,
      file.lastIndexOf('/'),
    ),
    _ => '',
  };

  ReportSummary at(DateTime updatedAt) => ReportSummary(
    id: id,
    libraryId: libraryId,
    title: title,
    updatedAt: updatedAt,
    canManage: canManage,
    kind: kind,
    file: file,
    fileFailed: fileFailed,
  );

  /// It with what the server now says of its title and its file.
  ReportSummary inState(ReportState state) => ReportSummary(
    id: id,
    libraryId: libraryId,
    title: state.title,
    updatedAt: updatedAt,
    canManage: canManage,
    kind: kind,
    file: state.file,
    fileFailed: state.fileFailed,
  );

  ReportState get state => (title: title, file: file, fileFailed: fileFailed);

  static ReportSummary fromJson(Object? json) => switch (json) {
    {
      'id': final int id,
      'library_id': final int libraryId,
      'title': final String title,
      'updated_at': final int updatedAt,
      'can_manage': final bool canManage,
    } =>
      ReportSummary(
        id: id,
        libraryId: libraryId,
        title: title,
        updatedAt: _time(updatedAt),
        canManage: canManage,
        kind: ReportKind.fromJson(json['kind']),
        // A copy kept by an app from before reports had files lacks both.
        file: json['file'] as String?,
        fileFailed: json['file_failed'] == true,
      ),
    _ => throw const FormatException('Not a report.'),
  };
}

/// A report with its lines as they were at [revision].
class ReportContent {
  const ReportContent({
    required this.summary,
    required this.revision,
    required this.lines,
  });

  final ReportSummary summary;
  final int revision;
  final List<ReportLine> lines;

  static ReportContent fromJson(Object? json) => switch (json) {
    {'revision': final int revision, 'lines': final Object lines} =>
      ReportContent(
        summary: ReportSummary.fromJson(json),
        revision: revision,
        lines: ReportLine.listFromJson(lines),
      ),
    _ => throw const FormatException("Not a report's content."),
  };
}

/// An edit to send, under an id of its own: sent twice, the server takes it once.
@immutable
class SentEdit {
  const SentEdit(this.id, this.edit);

  final String id;
  final ReportEdit edit;

  Map<String, Object?> toJson() => {'id': id, 'op': edit.toJson()};

  static SentEdit fromJson(Object? json) => switch (json) {
    {'id': final String id, 'op': final Object op} => SentEdit(
      id,
      ReportEdit.fromJson(op),
    ),
    _ => throw const FormatException('Not a sent edit.'),
  };
}

/// What came of an edit, as the report's log has it.
typedef LoggedEdit = ({int revision, ReportEdit edit});

/// The report's log after some revision, and the [revision] the report is at. [edits] may stop
/// before it, or leave out its start: then only the report itself says what it holds.
class ReportChanges {
  const ReportChanges({required this.revision, required this.edits});

  final int revision;
  final List<LoggedEdit> edits;

  static ReportChanges fromJson(Object? json) => switch (json) {
    {'revision': final int revision, 'ops': final List<Object?> ops} =>
      ReportChanges(
        revision: revision,
        edits: [
          for (final op in ops)
            switch (op) {
              {'revision': final int revision, 'op': final Object op} => (
                revision: revision,
                edit: ReportEdit.fromJson(op),
              ),
              _ => throw const FormatException(
                "Not an entry of a report's log.",
              ),
            },
        ],
      ),
    _ => throw const FormatException("Not a report's changes."),
  };
}

/// What a report's event stream tells.
sealed class ReportEvent {
  const ReportEvent();
}

final class ReportStated extends ReportEvent {
  const ReportStated(this.state);

  final ReportState state;
}

final class ReportEdited extends ReportEvent {
  const ReportEdited(this.changes);

  final ReportChanges changes;
}

final class ReportDeleted extends ReportEvent {
  const ReportDeleted();
}

/// A point in a report's history that can be read and restored.
typedef ReportVersion = ({int revision, DateTime createdAt});

/// The reports on the book server, in its libraries of reports.
class ReportsApi {
  const ReportsApi(this._client);

  /// The most edits the server takes at once.
  static const mostEdits = 500;

  /// The most characters it takes in a line.
  static const longestLine = 10000;

  static const _path = '/api/v1/reports';

  final ApiClient _client;

  static String _of(int libraryId) => '$_path/libraries/$libraryId/items';

  /// The library's reports, the last changed first.
  Future<List<ReportSummary>> reports(
    String sessionToken,
    int libraryId,
  ) async =>
      switch (await _client.getJson(_of(libraryId), bearer: sessionToken)) {
        final List<Object?> reports => [
          for (final report in reports) ReportSummary.fromJson(report),
        ],
        _ => throw const FormatException('Not a list of reports.'),
      };

  /// A new report of [kind], its file in [folder], a path inside the library's folder.
  Future<ReportContent> create(
    String sessionToken,
    int libraryId,
    String title, {
    String folder = '',
    ReportKind kind = ReportKind.markdown,
  }) async => ReportContent.fromJson(
    await _client.postJson(
      _of(libraryId),
      body: {
        'title': title,
        if (folder.isNotEmpty) 'folder': folder,
        if (kind != ReportKind.markdown) 'kind': kind.name,
      },
      bearer: sessionToken,
    ),
  );

  Future<ReportContent> report(String sessionToken, int id) async =>
      ReportContent.fromJson(
        await _client.getJson('$_path/$id', bearer: sessionToken),
      );

  /// The Word document [id], read from its file.
  Future<WordDocument> document(String sessionToken, int id) async =>
      WordDocument.fromJson(
        await _client.getJson('$_path/$id/document', bearer: sessionToken),
      );

  /// Puts [blocks] into the file of the Word document [id], opened at [basedOn].
  Future<WordDocument> saveDocument(
    String sessionToken,
    int id, {
    required int basedOn,
    required List<WordBlock> blocks,
  }) async => WordDocument.fromJson(
    await _client.putJson(
      '$_path/$id/document',
      body: {
        'based_on': basedOn,
        'blocks': [for (final block in blocks) block.toJson()],
        // Says that they hold every look, so what they leave out is taken away.
        'looks': true,
      },
      bearer: sessionToken,
    ),
  );

  /// The Excel file [id] with one [sheet], the first when null, its numbers written as in [language].
  Future<Workbook> workbook(
    String sessionToken,
    int id, {
    int? sheet,
    required String language,
  }) async => Workbook.fromJson(
    await _client.getJson(
      Uri(
        path: '$_path/$id/workbook',
        queryParameters: {'sheet': ?sheet?.toString(), 'language': language},
      ).toString(),
      bearer: sessionToken,
    ),
  );

  /// Puts [changes] into the Excel file [id], opened at [basedOn]; answers it with [sheet].
  Future<Workbook> saveWorkbook(
    String sessionToken,
    int id, {
    required int basedOn,
    required WorkbookChanges changes,
    required int sheet,
    required String language,
  }) async => Workbook.fromJson(
    await _client.putJson(
      '$_path/$id/workbook',
      body: {
        'based_on': basedOn,
        ...changes.toJson(),
        'sheet': sheet,
        'language': language,
      },
      bearer: sessionToken,
    ),
  );

  /// What the formulas of [sheet] in the Excel file [id], opened at [basedOn], would come to with
  /// [changes]; nothing is saved.
  Future<Map<Place, CellResult>> workbookResults(
    String sessionToken,
    int id, {
    required int basedOn,
    required WorkbookChanges changes,
    required int sheet,
    required String language,
  }) async => resultsFromJson(
    await _client.postJson(
      '$_path/$id/workbook/results',
      body: {
        'based_on': basedOn,
        ...changes.toJson(),
        'sheet': sheet,
        'language': language,
      },
      bearer: sessionToken,
    ),
  );

  /// Makes [change] to the sheets of the Excel file [id], opened at [basedOn] with [sheet] shown;
  /// answers it with the sheet to show now.
  Future<Workbook> changeSheets(
    String sessionToken,
    int id, {
    required int basedOn,
    required SheetChange change,
    required int sheet,
    required String language,
  }) async => Workbook.fromJson(
    await _client.putJson(
      '$_path/$id/workbook',
      body: {
        'based_on': basedOn,
        'changes': const <Object?>[],
        'sheet_change': change.toJson(),
        'sheet': sheet,
        'language': language,
      },
      bearer: sessionToken,
    ),
  );

  /// The PowerPoint file [id].
  Future<Presentation> presentation(String sessionToken, int id) async =>
      Presentation.fromJson(
        await _client.getJson('$_path/$id/presentation', bearer: sessionToken),
      );

  /// Puts [changes] into the PowerPoint file [id], opened at [basedOn].
  Future<Presentation> savePresentation(
    String sessionToken,
    int id, {
    required int basedOn,
    required List<TextChange> changes,
  }) async => Presentation.fromJson(
    await _client.putJson(
      '$_path/$id/presentation',
      body: {
        'based_on': basedOn,
        'changes': [for (final change in changes) change.toJson()],
      },
      bearer: sessionToken,
    ),
  );

  /// Where the picture [number] of the PowerPoint file [id] is, as the file is at [revision].
  static String picturePath(int id, int number, int revision) =>
      '$_path/$id/presentation/pictures/$number?revision=$revision';

  /// The file of the report [id] as the server has it; of a Markdown one, with every edit sent.
  Future<Uint8List> file(String sessionToken, int id) async {
    // Not `getBytes`: its timeout covers the whole answer, too short for a large file.
    final answer = await _client.stream(
      '$_path/$id/file',
      bearer: sessionToken,
    );
    return answer.stream.toBytes();
  }

  Future<ReportSummary> rename(
    String sessionToken,
    int id,
    String title,
  ) async => ReportSummary.fromJson(
    await _client.patchJson(
      '$_path/$id',
      body: {'title': title},
      bearer: sessionToken,
    ),
  );

  Future<void> delete(String sessionToken, int id) async {
    await _client.deleteJson('$_path/$id', bearer: sessionToken);
  }

  /// Sends [edits], made on the report as it was at [basedOn]: all of them count, or none. Answers
  /// the log from there on, with what came of them.
  Future<ReportChanges> send(
    String sessionToken,
    int id, {
    required int basedOn,
    required List<SentEdit> edits,
  }) async => ReportChanges.fromJson(
    await _client.postJson(
      '$_path/$id/ops',
      body: {
        'based_on': basedOn,
        'ops': [for (final edit in edits) edit.toJson()],
      },
      bearer: sessionToken,
    ),
  );

  /// Opens the report's event stream, once its answer's head has come. It starts with the title,
  /// the state of its file and the log after the revision [after]; it ends with the report or the session's token.
  Future<Stream<ReportEvent>> events(
    String sessionToken,
    int id, {
    required int after,
  }) => openEventStream(
    _client,
    '$_path/$id/events?after=$after',
    bearer: sessionToken,
    read: _event,
  );

  /// The report's versions, the newest first.
  Future<List<ReportVersion>> versions(String sessionToken, int id) async =>
      switch (await _client.getJson(
        '$_path/$id/versions',
        bearer: sessionToken,
      )) {
        final List<Object?> versions => [
          for (final version in versions)
            switch (version) {
              {
                'revision': final int revision,
                'created_at': final int createdAt,
              } =>
                (revision: revision, createdAt: _time(createdAt)),
              _ => throw const FormatException("Not a report's version."),
            },
        ],
        _ => throw const FormatException("Not a report's versions."),
      };

  /// The report's lines as they were at [revision].
  Future<List<ReportLine>> version(
    String sessionToken,
    int id,
    int revision,
  ) async => switch (await _client.getJson(
    '$_path/$id/versions/$revision',
    bearer: sessionToken,
  )) {
    {'lines': final Object lines} => ReportLine.listFromJson(lines),
    _ => throw const FormatException("Not a report's version."),
  };

  /// Makes the report say again what it said at [revision], by new edits.
  Future<ReportContent> restore(
    String sessionToken,
    int id,
    int revision,
  ) async => ReportContent.fromJson(
    await _client.postJson(
      '$_path/$id/restorations',
      body: {'revision': revision},
      bearer: sessionToken,
    ),
  );
}

ReportEvent? _event(String name, String data) => switch (name) {
  'title' => switch (jsonDecode(data)) {
    {
      'title': final String title,
      'file': final String? file,
      'file_failed': final bool fileFailed,
    } =>
      ReportStated((title: title, file: file, fileFailed: fileFailed)),
    _ => throw const FormatException("Not a report's title."),
  },
  'ops' => ReportEdited(ReportChanges.fromJson(jsonDecode(data))),
  'deleted' => const ReportDeleted(),
  _ => null,
};

DateTime _time(int seconds) =>
    DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
