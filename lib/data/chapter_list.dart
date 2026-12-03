import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/manage_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:flutter/foundation.dart';

/// The chapters added to the book [bookId] by hand, as the server lists them — by page, those of
/// one page in the order they were added: none until they have loaded, and none when they can't be
/// had — a server older than chapters answers 404 — so a reader never waits for them, nor fails
/// without them. An admin's change shows once the server has it.
class ChapterList extends ValueNotifier<List<Chapter>> {
  ChapterList({required this.session, required this.bookId}) : super(const []);

  final SessionController session;
  final int bookId;
  var _disposed = false;

  /// Asks the server for the chapters; a failure leaves the list as it is.
  Future<void> load() async {
    try {
      _show(
        await session.authorized(
          (api, sessionToken) =>
              BrowseApi(api).chaptersOf(bookId, sessionToken),
        ),
      );
    } on Exception {
      // The book's own contents still show.
    }
  }

  /// Adds a chapter called [name] starting on [page], counted from 0. A refusal throws, and the list
  /// stays as it was.
  Future<void> add({required String name, required int page}) async {
    final added = await session.authorized(
      (api, sessionToken) =>
          ManageApi(api)
              .addChapter(sessionToken, bookId, name: name, page: page),
    );
    _show([...value, added]);
  }

  /// Gives [chapter] the name [name] and the page [page], counted from 0; a refusal throws.
  Future<void> change(
    Chapter chapter, {
    required String name,
    required int page,
  }) async {
    final changed = await session.authorized(
      (api, sessionToken) =>
          ManageApi(api)
              .changeChapter(sessionToken, chapter.id, name: name, page: page),
    );
    _show([
      for (final shown in value) shown.id == changed.id ? changed : shown,
    ]);
  }

  /// Removes [chapter]; a refusal throws.
  Future<void> remove(Chapter chapter) async {
    await session.authorized(
      (api, sessionToken) =>
          ManageApi(api).removeChapter(sessionToken, chapter.id),
    );
    _show([
      for (final shown in value)
        if (shown.id != chapter.id) shown,
    ]);
  }

  /// Shows [chapters] in the server's order, unless the reader has closed meanwhile.
  void _show(List<Chapter> chapters) {
    if (!_disposed) {
      value = chapters
        ..sort(
          (a, b) => a.page != b.page
              ? a.page.compareTo(b.page)
              : a.id.compareTo(b.id),
        );
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
