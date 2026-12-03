import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:flutter/foundation.dart';

/// The chapters added to the book [bookId] by hand, as the server lists them: none until they have
/// loaded, and none when they can't be had — a server older than chapters answers 404 — so a
/// reader never waits for them, nor fails without them.
class ChapterList extends ValueNotifier<List<Chapter>> {
  ChapterList({required this.session, required this.bookId}) : super(const []);

  final SessionController session;
  final int bookId;
  var _disposed = false;

  /// Asks the server for the chapters; a failure leaves the list as it is.
  Future<void> load() async {
    try {
      final chapters = await session.authorized(
        (api, sessionToken) => BrowseApi(api).chaptersOf(bookId, sessionToken),
      );
      // The reader may have closed while the server answered.
      if (!_disposed) {
        value = chapters;
      }
    } on Exception {
      // The book's own contents still show.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
