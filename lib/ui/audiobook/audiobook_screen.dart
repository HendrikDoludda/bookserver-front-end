import 'dart:async';

import 'package:bookserver/data/audiobook_player.dart';
import 'package:bookserver/data/audiobook_source.dart';
import 'package:bookserver/data/book_server_audiobook.dart';
import 'package:bookserver/data/preferences.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/audiobook/audiobook_cover.dart';
import 'package:bookserver/ui/book_names.dart';
import 'package:bookserver/ui/duration_text.dart';
import 'package:bookserver/ui/player/chapters.dart';
import 'package:bookserver/ui/player/player_menu.dart';
import 'package:bookserver/ui/player/player_panel.dart';
import 'package:bookserver/ui/preferences_scope.dart';
import 'package:bookserver/ui/readers/next_book.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// The audio book [player] has loaded: its cover, title and chapter, the controls, one seek bar
/// over the whole book, its chapters to jump to, its speed and the sleep timer; at its end, the
/// next book of its series, which plays here in its place.
class AudiobookScreen extends StatelessWidget {
  const AudiobookScreen({super.key, required this.player});

  final AudiobookPlayer player;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: player,
    builder: (context, _) {
      final book = player.book;
      return Scaffold(
        appBar: AppBar(
          title: Text(book?.title ?? ''),
          actions: [
            if (player.chapters.isNotEmpty)
              IconButton(
                icon: const Icon(Icons.list),
                tooltip: context.t('player.chapters'),
                onPressed: () => showPlayerPanel(
                  context,
                  (_) => AudiobookChapters(player: player),
                ),
              ),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: Widths.form),
              child: Padding(
                padding: const EdgeInsets.all(Spacing.medium),
                child: Column(
                  children: [
                    if (book != null)
                      Expanded(child: AudiobookCover(book: book)),
                    const SizedBox(height: Spacing.medium),
                    ..._state(context, book),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );

  List<Widget> _state(BuildContext context, Audiobook? book) {
    if (player.failed) {
      return [Text(context.t('player.audio_failed'))];
    }
    if (player.loading || book == null) {
      return [const LinearProgressIndicator()];
    }
    final chapter = player.chapter;
    return [
      if (chapter != null)
        Text(
          chapterName(context, chapter),
          style: Theme.of(context).textTheme.titleMedium,
          textAlign: TextAlign.center,
        ),
      const SizedBox(height: Spacing.small),
      AudiobookSeekBar(player: player),
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconButton(
            icon: const Icon(Icons.replay),
            tooltip: context.t('player.back_15'),
            onPressed: () => unawaited(player.skip(-backStep)),
          ),
          IconButton.filled(
            iconSize: 48,
            icon: Icon(player.playing ? Icons.pause : Icons.play_arrow),
            tooltip: context.t(player.playing ? 'player.pause' : 'player.play'),
            onPressed: () =>
                unawaited(player.playing ? player.pause() : player.play()),
          ),
          IconButton(
            icon: const Icon(Icons.forward_30),
            tooltip: context.t('player.forward_30'),
            onPressed: () => unawaited(player.skip(forwardStep)),
          ),
        ],
      ),
      Wrap(
        alignment: WrapAlignment.center,
        children: [
          Tooltip(
            message: context.t('player.speed'),
            child: TextButton.icon(
              icon: const Icon(Icons.speed),
              label: Text(
                rateText(
                  context,
                  PreferencesScope.of(context).preferences.audiobookSpeed / 100,
                ),
              ),
              onPressed: () =>
                  showPlayerPanel(context, (_) => const AudiobookSpeed()),
            ),
          ),
          Tooltip(
            message: context.t('player.sleep_timer'),
            child: TextButton.icon(
              icon: Icon(
                player.sleepLeft != null || player.sleepsAtChapterEnd
                    ? Icons.bedtime
                    : Icons.bedtime_outlined,
              ),
              label: Text(switch (player.sleepLeft) {
                final left? => durationText(left),
                null when player.sleepsAtChapterEnd => context.t(
                  'player.sleep_chapter_end',
                ),
                null => context.t('player.sleep_timer'),
              }),
              onPressed: () => showPlayerPanel(
                context,
                (_) => AudiobookSleep(player: player),
              ),
            ),
          ),
        ],
      ),
      NextButton<Audiobook>(
        // A key of its own for each book: the next book's button asks for the one after it.
        key: ValueKey(book.id),
        ask: book.next,
        nameOf: (context, next) => switch (next) {
          BookServerAudiobook(:final book) => bookName(context, book),
          _ => next.title,
        },
        atEnd: _PlayedToEnd(player),
        onOpen: (next) => unawaited(_playNext(context, next)),
      ),
    ];
  }

  /// Opens [next] in the player, in place of the book that ended, and plays it; says so when it is
  /// a book to read, as a series of the book server's may hold.
  Future<void> _playNext(BuildContext context, Audiobook next) async {
    if (next case BookServerAudiobook(:final book) when !book.format.isAudio) {
      sayUnsupported(context);
      return;
    }
    await player.open(next);
    await player.play();
  }
}

/// Whether [player] played its book to the end.
class _PlayedToEnd implements ValueListenable<bool> {
  const _PlayedToEnd(this.player);

  final AudiobookPlayer player;

  @override
  bool get value => player.completed;

  @override
  void addListener(VoidCallback listener) => player.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => player.removeListener(listener);
}

/// The text key of the sleep timer's choice that waits for an end: the track's in a queue, the
/// chapter's in a book.
String sleepAtEndKey(AudiobookPlayer player) =>
    player.queue != null ? 'music.sleep_track_end' : 'player.sleep_chapter_end';

/// [chapter]'s name, or its number for one its file leaves unnamed.
String chapterName(BuildContext context, BookChapter chapter) =>
    chapter.name ??
    context.t('player.chapter_number', {
      'number': context.number(chapter.number),
    });

/// One bar over the whole book, notched where each chapter starts, with the place and the length
/// under it; dragging it moves the place shown, and letting go goes there.
class AudiobookSeekBar extends StatefulWidget {
  const AudiobookSeekBar({super.key, required this.player});

  final AudiobookPlayer player;

  @override
  State<AudiobookSeekBar> createState() => _AudiobookSeekBarState();
}

class _AudiobookSeekBarState extends State<AudiobookSeekBar> {
  /// Where the thumb is dragged to, while it is.
  Duration? _dragged;

  @override
  Widget build(BuildContext context) {
    final player = widget.player;
    final length = player.length ?? Duration.zero;
    final end = length.inMilliseconds;
    final at = _dragged ?? player.position;
    return Column(
      children: [
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackShape: ChapterTrackShape(
              marks: [
                for (final chapter in player.chapters)
                  if (chapter.start > Duration.zero && chapter.start < length)
                    chapter.start.inMilliseconds / end,
              ],
              color: Theme.of(context).colorScheme.scrim,
            ),
          ),
          child: Slider(
            value: end > 0 ? at.inMilliseconds.clamp(0, end).toDouble() : 0,
            max: end > 0 ? end.toDouble() : 1,
            onChanged: end > 0
                ? (value) => setState(
                    () => _dragged = Duration(milliseconds: value.round()),
                  )
                : null,
            onChangeEnd: (value) {
              setState(() => _dragged = null);
              unawaited(player.seek(Duration(milliseconds: value.round())));
            },
            semanticFormatterCallback: (value) => context.t('player.position', {
              'position': durationText(Duration(milliseconds: value.round())),
              'length': durationText(length),
            }),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Spacing.large),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [Text(durationText(at)), Text(durationText(length))],
          ),
        ),
      ],
    );
  }
}

/// The book's chapters, each with its name and start, the one playing marked; choosing one goes
/// there and closes the list.
class AudiobookChapters extends StatelessWidget {
  const AudiobookChapters({super.key, required this.player});

  final AudiobookPlayer player;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: player,
    builder: (context, _) {
      final playing = player.chapter;
      return ListView(
        shrinkWrap: true,
        children: [
          PanelHeading(context.t('player.chapters')),
          for (final chapter in player.chapters)
            ListTile(
              title: Text(chapterName(context, chapter)),
              subtitle: Text(durationText(chapter.start)),
              selected: chapter == playing,
              onTap: () {
                Navigator.of(context).pop();
                unawaited(player.seek(chapter.start));
              },
            ),
        ],
      );
    },
  );
}

/// How fast every audio book plays, from half to three times the normal speed, kept on the device.
class AudiobookSpeed extends StatelessWidget {
  const AudiobookSpeed({super.key});

  @override
  Widget build(BuildContext context) {
    final preferences = PreferencesScope.of(context);
    final speed = preferences.preferences.audiobookSpeed;
    String speedText(num percent) => rateText(context, percent / 100);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PanelHeading(context.t('player.speed')),
        Text(
          speedText(speed),
          style: Theme.of(context).textTheme.headlineSmall,
          textAlign: TextAlign.center,
        ),
        Slider(
          value: speed.toDouble(),
          min: Preferences.slowestSpeed.toDouble(),
          max: Preferences.fastestSpeed.toDouble(),
          divisions:
              (Preferences.fastestSpeed - Preferences.slowestSpeed) ~/
              Preferences.speedStep,
          label: speedText(speed),
          semanticFormatterCallback: (value) => speedText(value.round()),
          onChanged: (value) =>
              unawaited(preferences.setAudiobookSpeed(value.round())),
        ),
        Center(
          child: TextButton(
            onPressed: speed == 100
                ? null
                : () => unawaited(preferences.setAudiobookSpeed(100)),
            child: Text(context.t('player.speed_normal')),
          ),
        ),
        const SizedBox(height: Spacing.medium),
      ],
    );
  }
}

/// The sleep timer's choices — off, a time, or the end of the chapter playing in a book with
/// chapters, or of the track playing in a queue — the one set marked; choosing one sets it and
/// closes the list.
class AudiobookSleep extends StatelessWidget {
  const AudiobookSleep({super.key, required this.player});

  /// The times offered, in minutes.
  static const minutes = [5, 10, 15, 30, 45, 60, 90, 120];

  final AudiobookPlayer player;

  @override
  Widget build(BuildContext context) {
    void choose(VoidCallback set) {
      Navigator.of(context).pop();
      set();
    }

    return ListView(
      shrinkWrap: true,
      children: [
        PanelHeading(context.t('player.sleep_timer')),
        ListTile(
          title: Text(context.t('player.sleep_off')),
          selected: player.sleepLeft == null && !player.sleepsAtChapterEnd,
          onTap: () => choose(player.sleepOff),
        ),
        for (final time in minutes)
          ListTile(
            title: Text(
              context.t('player.sleep_minutes', {
                'minutes': context.number(time),
              }),
            ),
            onTap: () =>
                choose(() => player.sleepAfter(Duration(minutes: time))),
          ),
        if (player.chapters.isNotEmpty || player.queue != null)
          ListTile(
            title: Text(context.t(sleepAtEndKey(player))),
            selected: player.sleepsAtChapterEnd,
            onTap: () => choose(player.sleepAtChapterEnd),
          ),
      ],
    );
  }
}
