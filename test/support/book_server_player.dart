import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/book_server_audiobook.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/session_controller.dart';

/// The book server's books in a player, as `openBook` opens them there.
extension BookServerPlayer on AudiobookPlayer {
  Future<void> openBook(
    SessionController session,
    Book book, {
    Duration? start,
  }) => open(
    BookServerAudiobook(session, book, downloads: downloads),
    start: start,
  );

  /// The book server's book loaded.
  Book? get serverBook => switch (book) {
    BookServerAudiobook(:final book) => book,
    _ => null,
  };
}
