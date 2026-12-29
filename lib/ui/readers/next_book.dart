import 'dart:async';

import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/book_names.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// Says that the app can't show a book of this format.
void sayUnsupported(BuildContext context) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(context.t('reader.unsupported'))));
}

/// A [NextButton] for a reader: the book after book [bookId] on the book server.
class NextBookButton extends StatelessWidget {
  const NextBookButton({
    super.key,
    required this.session,
    required this.bookId,
    required this.atEnd,
    required this.onOpen,
  });

  final SessionController session;
  final int bookId;
  final ValueListenable<bool> atEnd;
  final ValueChanged<Book> onOpen;

  @override
  Widget build(BuildContext context) => NextButton<Book>(
    ask: () => session.authorized(
      (api, sessionToken) => BrowseApi(api).nextBook(bookId, sessionToken),
    ),
    nameOf: bookName,
    atEnd: atEnd,
    onOpen: onOpen,
  );
}

/// "Next: Volume 5", shown while [atEnd] says a book's end is reached — on screen in a reader,
/// played to on the audiobook screen: hands [onOpen] the book after it in its series' reading
/// order, which [ask] answers, named by [nameOf] as its card names it.
///
/// The next book is asked for once, as the button is first built — a reader or the audiobook screen
/// builds it once its book is open — so it is known by the time the end shows. The last book, and one in no series,
/// shows none; after a failed ask, the end showing asks again.
class NextButton<T extends Object> extends StatefulWidget {
  const NextButton({
    super.key,
    required this.ask,
    required this.nameOf,
    required this.atEnd,
    required this.onOpen,
  });

  final Future<T?> Function() ask;
  final String Function(BuildContext context, T next) nameOf;
  final ValueListenable<bool> atEnd;
  final ValueChanged<T> onOpen;

  @override
  State<NextButton<T>> createState() => _NextButtonState<T>();
}

class _NextButtonState<T extends Object> extends State<NextButton<T>> {
  /// The book after this one; null until the answer is in, and for the last book.
  T? _next;

  /// Whether the next book was asked for: on its way, or in.
  var _asked = false;

  @override
  void initState() {
    super.initState();
    widget.atEnd.addListener(_endChanged);
    // After the frame: an ask starts a request, which a build must not.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _ask();
      }
    });
  }

  @override
  void didUpdateWidget(NextButton<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.atEnd != widget.atEnd) {
      oldWidget.atEnd.removeListener(_endChanged);
      widget.atEnd.addListener(_endChanged);
    }
  }

  @override
  void dispose() {
    widget.atEnd.removeListener(_endChanged);
    super.dispose();
  }

  void _endChanged() {
    if (widget.atEnd.value) {
      _ask();
    }
  }

  /// Asks for the next book, unless it is on its way or in.
  void _ask() {
    if (!_asked) {
      _asked = true;
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    try {
      final next = await widget.ask();
      if (mounted) {
        setState(() => _next = next);
      }
    } on Exception {
      _asked = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: widget.atEnd,
      builder: (context, atEnd, _) => switch (_next) {
        final next? when atEnd => FloatingActionButton.extended(
          // Never flies into a floating button of the screen below as the reader closes.
          heroTag: null,
          onPressed: () => widget.onOpen(next),
          label: Text(
            context.t('reader.next_book', {
              'name': widget.nameOf(context, next),
            }),
          ),
        ),
        _ => const SizedBox.shrink(),
      },
    );
  }
}
