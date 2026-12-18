import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/browse_api.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// The system's controls for the audio book loaded — the lock screen, the notification, media
/// keys — through audio_service: their commands go to the [AudiobookPlayer], and what it plays
/// shows in them.
class AudiobookHandler extends BaseAudioHandler {
  AudiobookHandler({
    required this._player,
    this._folder = getTemporaryDirectory,
    this._clock = DateTime.now,
  }) {
    _player.addListener(_playerChanged);
    _playerChanged();
  }

  /// How far into a chapter Previous goes back to its start, not to the chapter before.
  static const restartAfter = Duration(seconds: 3);

  // The system runs the place on by itself while the book plays; a gap smaller than this from
  // where it runs it to isn't worth a call to the platform.
  static const _drift = Duration(seconds: 1);

  final AudiobookPlayer _player;
  final Future<Directory> Function() _folder;
  final DateTime Function() _clock;

  /// The book whose cover was saved or is on its way, the file it is in once saved, and the
  /// files saved so far, which name each one.
  int? _coverOf;
  File? _cover;
  var _saved = 0;
  var _saving = Future<void>.value();

  /// Completes once every cover asked for so far is saved, or dropped.
  @visibleForTesting
  Future<void> get coversSaved => _saving;

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  /// Stops the book and unloads it, as the mini player's Close does.
  @override
  Future<void> stop() => _player.close();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> rewind() => _player.skip(-backStep);

  @override
  Future<void> fastForward() => _player.skip(forwardStep);

  /// Goes to the next chapter's start; from the last, nowhere.
  @override
  Future<void> skipToNext() async {
    final at = _player.position;
    final next = _player.chapters.where((chapter) => chapter.start > at);
    if (next.firstOrNull case final chapter?) {
      await _player.seek(chapter.start);
    }
  }

  /// Goes to the start of the chapter playing, or within [restartAfter] of it to the start of the
  /// one before; without one, to the book's start.
  @override
  Future<void> skipToPrevious() {
    final before = _player.position - restartAfter;
    final chapter = _player.chapters
        .where((chapter) => chapter.start <= before)
        .lastOrNull;
    return _player.seek(chapter?.start ?? Duration.zero);
  }

  void _playerChanged() {
    _publishItem();
    _publishState();
  }

  void _publishState() {
    final state = _state();
    final last = playbackState.value;
    if (_sameButPlace(state, last) && _onCourse(state, last)) {
      return;
    }
    playbackState.add(state);
  }

  PlaybackState _state() {
    final player = _player;
    final shown = player.book != null;
    final chapters = player.chapters.isNotEmpty;
    // The compact notification keeps back, play and forward, after Previous where it shows.
    final first = chapters ? 1 : 0;
    return PlaybackState(
      processingState: switch (player) {
        _ when !shown => AudioProcessingState.idle,
        AudiobookPlayer(failed: true) => AudioProcessingState.error,
        AudiobookPlayer(loading: true) => AudioProcessingState.loading,
        AudiobookPlayer(buffering: true) => AudioProcessingState.buffering,
        AudiobookPlayer(completed: true) => AudioProcessingState.completed,
        _ => AudioProcessingState.ready,
      },
      playing: player.playing,
      controls: [
        if (shown) ...[
          if (chapters) MediaControl.skipToPrevious,
          MediaControl.rewind,
          if (player.playing) MediaControl.pause else MediaControl.play,
          MediaControl.fastForward,
          if (chapters) MediaControl.skipToNext,
        ],
      ],
      androidCompactActionIndices: shown ? [first, first + 1, first + 2] : null,
      systemActions: shown ? const {MediaAction.seek} : const {},
      updatePosition: player.position,
      speed: player.rate,
      updateTime: _clock(),
    );
  }

  /// [a] and [b] differ in nothing but the place.
  static bool _sameButPlace(PlaybackState a, PlaybackState b) =>
      a.processingState == b.processingState &&
      a.playing == b.playing &&
      a.speed == b.speed &&
      listEquals(a.controls, b.controls);

  /// [now]'s place is where the system runs [last]'s on to by [now]'s time, give or take
  /// [_drift]: on at [last]'s speed while it plays and is ready, held otherwise.
  static bool _onCourse(PlaybackState now, PlaybackState last) {
    final ran =
        last.playing && last.processingState == AudioProcessingState.ready
        ? now.updateTime.difference(last.updateTime) * last.speed
        : Duration.zero;
    return (now.updatePosition - (last.updatePosition + ran)).abs() < _drift;
  }

  void _publishItem() {
    final book = _player.book;
    if (book == null) {
      return;
    }
    if (book.id != _coverOf) {
      _coverOf = book.id;
      final before = _cover;
      _cover = null;
      _saving = Future.wait([_saving, _saveCover(book), _delete(before)]);
    }
    final item = MediaItem(
      id: '${book.id}',
      title: book.shownTitle,
      artist: book.author,
      album: book.seriesName,
      duration: _player.length,
      artUri: _cover?.uri,
    );
    // A media item equals any other with its id.
    if (mediaItem.value case final last?
        when last.id == item.id &&
            last.title == item.title &&
            last.artist == item.artist &&
            last.album == item.album &&
            last.duration == item.duration &&
            last.artUri == item.artUri) {
      return;
    }
    mediaItem.add(item);
  }

  /// Saves [book]'s cover — a downloaded book's from the device — to a file of its own for the
  /// system's controls, which can't send the sign-in for it; a book without one shows none.
  Future<void> _saveCover(Book book) async {
    final File file;
    try {
      final List<int> bytes =
          await _player.downloads?.stored(book.id)?.cover?.readAsBytes() ??
          await _player.session.authorized(
            (api, sessionToken) => api.getBytes(
              coverPath(CoverKind.book, book.id),
              bearer: sessionToken,
            ),
          );
      final folder = await _folder();
      // A new name each time: Android keeps the picture it read from a path.
      file = File(
        '${folder.path}${Platform.pathSeparator}audiobook-cover-${++_saved}',
      );
      await file.writeAsBytes(bytes, flush: true);
    } on Exception {
      return;
    }
    if (_coverOf == book.id) {
      _cover = file;
      _publishItem();
    } else {
      await _delete(file);
    }
  }

  static Future<void> _delete(File? file) async {
    try {
      await file?.delete();
    } on FileSystemException {
      // The temporary folder is the system's to clear.
    }
  }
}
