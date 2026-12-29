import 'package:bookserver/data/audiobook_source.dart';
import 'package:bookserver/data/book_server_audiobook.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/ui/cover.dart';
import 'package:bookserver/ui/source_image.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// [book]'s cover; the placeholder while it loads, and in its place when there is none.
class AudiobookCover extends StatelessWidget {
  const AudiobookCover({super.key, required this.book});

  final Audiobook book;

  @override
  Widget build(BuildContext context) => switch (book) {
    // As its card shows it, so the picture the card loaded serves here too.
    BookServerAudiobook(:final session, :final book) => Cover(
      session: session,
      kind: CoverKind.book,
      id: book.id,
    ),
    final book => AspectRatio(
      aspectRatio: Covers.aspectRatio,
      child: Image(
        image: ResizeImage(
          SourceImage(
            of: (book.id, 'cover'),
            load: () => book.cover(width: Covers.decodeWidth),
          ),
          width: Covers.decodeWidth,
        ),
        fit: BoxFit.cover,
        // The title next to the cover says what it shows.
        excludeFromSemantics: true,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) =>
            wasSynchronouslyLoaded || frame != null
            ? child
            : const CoverPlaceholder(),
        errorBuilder: (context, error, stackTrace) => const CoverPlaceholder(),
      ),
    ),
  };
}
