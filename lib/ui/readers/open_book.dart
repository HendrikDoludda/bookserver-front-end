import 'dart:async';

import 'package:bookserver/data/account_controller.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:bookserver/data/downloads.dart';
import 'package:bookserver/data/session_controller.dart';
import 'package:bookserver/data/time_log.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/audiobook/audiobook_screen.dart';
import 'package:bookserver/ui/full_screen_route.dart';
import 'package:bookserver/ui/readers/epub_reader.dart';
import 'package:bookserver/ui/readers/page_reader.dart';
import 'package:bookserver/ui/readers/pdf_reader.dart';
import 'package:bookserver/ui/time_log_scope.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Opens [book] in the reader for its format — an audio book in [audiobooks], on its screen — or
/// says the app can't show it yet, as it says for an audio book without [audiobooks]. The next book
/// a reader offers at the end opens in the same screen, in place of the one before, so this is done
/// once the last book read closes. [account] tells the readers whether the user is an admin;
/// without it they count as none. [downloads] holds the books read from the device; without it
/// every book is read from the server. [startAt] opens the first book there in place of the user's
/// own place.
Future<void> openBook(
  BuildContext context,
  SessionController session,
  Book book, {
  AudiobookPlayer? audiobooks,
  AccountController? account,
  DownloadsController? downloads,
  StartAt? startAt,
}) async {
  if (book.format == BookFormat.unsupported ||
      (book.format.isAudio && audiobooks == null)) {
    _sayUnsupported(context);
    return;
  }
  if (audiobooks != null && book.format.isAudio) {
    unawaited(audiobooks.open(book));
    await Navigator.of(context).push(
      FullScreenRoute<void>(
        builder: (_) => AudiobookScreen(player: audiobooks),
      ),
    );
    return;
  }
  await Navigator.of(context).push(
    FullScreenRoute<void>(
      builder: (_) => _ReadingScreen(
        session: session,
        book: book,
        account: account,
        downloads: downloads,
        startAt: startAt,
      ),
    ),
  );
}

void _sayUnsupported(BuildContext context) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(context.t('reader.unsupported'))));
}

/// The one screen books are read in: the first book, then each next one its reader opens. The time
/// spent reading them goes to the app's [TimeLog].
class _ReadingScreen extends StatefulWidget {
  const _ReadingScreen({
    required this.session,
    required this.book,
    this.account,
    this.downloads,
    this.startAt,
  });

  final SessionController session;
  final Book book;
  final AccountController? account;
  final DownloadsController? downloads;
  final StartAt? startAt;

  @override
  State<_ReadingScreen> createState() => _ReadingScreenState();
}

class _ReadingScreenState extends State<_ReadingScreen> {
  late var _book = widget.book;

  /// The first book's place to open at; a next book opens at the user's own.
  late var _startAt = widget.startAt;

  /// Null where the app measures no time.
  ReadingTime? _time;
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    if (TimeLogScope.read(context) case final log?) {
      final time = _time = ReadingTime(log);
      // Hidden, not merely without focus: beside another window a book is still read.
      _lifecycle = AppLifecycleListener(
        onHide: time.hidden,
        onShow: time.visible,
      );
      HardwareKeyboard.instance.addHandler(_keyPressed);
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_keyPressed);
    _lifecycle?.dispose();
    _time?.closed();
    super.dispose();
  }

  bool _keyPressed(KeyEvent event) {
    _time?.moved();
    return false;
  }

  void _openNext(Book next) {
    if (next.format == BookFormat.unsupported || next.format.isAudio) {
      _sayUnsupported(context);
      return;
    }
    _time?.closed();
    setState(() {
      _book = next;
      _startAt = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    // A key of its own for each book: the reader before closes, saving its place, and a fresh one
    // opens.
    final key = ValueKey(_book.id);
    final id = _book.id;
    void onShown() => _time?.shown(id);
    final reader = switch (_book.format) {
      BookFormat.cbz || BookFormat.imageComic => PageReader(
        key: key,
        session: widget.session,
        book: _book,
        account: widget.account,
        downloads: widget.downloads,
        onNext: _openNext,
        startAt: _startAt,
        onShown: onShown,
      ),
      BookFormat.pdf => PdfReader(
        key: key,
        session: widget.session,
        book: _book,
        account: widget.account,
        downloads: widget.downloads,
        onNext: _openNext,
        startAt: _startAt,
        onShown: onShown,
      ),
      BookFormat.epub => EpubReader(
        key: key,
        session: widget.session,
        book: _book,
        account: widget.account,
        downloads: widget.downloads,
        onNext: _openNext,
        startAt: _startAt,
        onShown: onShown,
      ),
      // Never shown: neither openBook nor a Next lets such a book in.
      BookFormat.audio ||
      BookFormat.audioFolder ||
      BookFormat.unsupported => const SizedBox.shrink(),
    };
    final time = _time;
    return time == null
        ? reader
        : Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) => time.moved(),
            onPointerMove: (_) => time.moved(),
            onPointerSignal: (_) => time.moved(),
            onPointerPanZoomUpdate: (_) => time.moved(),
            child: reader,
          );
  }
}
