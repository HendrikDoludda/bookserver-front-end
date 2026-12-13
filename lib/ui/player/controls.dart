import 'dart:async';

import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/duration_text.dart';
import 'package:bookserver/ui/player/player_controller.dart';
import 'package:bookserver/ui/player/quality_menu.dart';
import 'package:bookserver/ui/player/skip_button.dart';
import 'package:bookserver/ui/player/video_engine.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// The player's own controls over the video, the same in place and over the full screen: Back
/// and the title, the audio, subtitle and quality choices, play and pause with a jump back and
/// ahead, the bar to seek with and full screen. They hide while the video plays untouched; Skip
/// shows while an intro or the credits run.
class PlayerControls extends StatefulWidget {
  const PlayerControls({
    super.key,
    required this.player,
    required this.view,
    required this.title,
    this.subheading,
  });

  final PlayerController player;
  final VideoView view;
  final String title;

  /// A line under the title, such as an episode's number and name.
  final String? subheading;

  static const hideAfter = Duration(seconds: 3);
  static const back = Duration(seconds: 10);
  static const ahead = Duration(seconds: 30);

  @override
  State<PlayerControls> createState() => _PlayerControlsState();
}

class _PlayerControlsState extends State<PlayerControls> {
  var _shown = true;
  var _playing = false;
  Timer? _hide;

  /// The bar's place while it is dragged, in milliseconds.
  double? _dragged;

  PlayerController get _player => widget.player;

  @override
  void initState() {
    super.initState();
    _player.engine.status.addListener(_onStatus);
    _onStatus();
  }

  @override
  void dispose() {
    _hide?.cancel();
    _player.engine.status.removeListener(_onStatus);
    super.dispose();
  }

  void _onStatus() {
    final playing = _player.engine.status.value.playing;
    if (playing == _playing) {
      return;
    }
    _playing = playing;
    if (playing) {
      _hideLater();
    } else {
      _hide?.cancel();
      if (!_shown) {
        setState(() => _shown = true);
      }
    }
  }

  /// Shows the controls after a touch, a click or a key, for a while if the video plays.
  void _poke() {
    if (!_shown) {
      setState(() => _shown = true);
    }
    _hideLater();
  }

  void _hideLater() {
    _hide?.cancel();
    if (_playing) {
      _hide = Timer(PlayerControls.hideAfter, () {
        if (mounted) {
          setState(() => _shown = false);
        }
      });
    }
  }

  void _toggleShown() {
    if (_shown && _playing) {
      _hide?.cancel();
      setState(() => _shown = false);
    } else {
      _poke();
    }
  }

  void _do(Future<void> Function() action) {
    _poke();
    unawaited(action());
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.space || key == LogicalKeyboardKey.keyK) {
      _do(_player.playOrPause);
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      _do(() => _player.seekBy(-PlayerControls.back));
    } else if (key == LogicalKeyboardKey.arrowRight) {
      _do(() => _player.seekBy(PlayerControls.ahead));
    } else if (key == LogicalKeyboardKey.keyF) {
      _do(() => widget.view.toggleFullscreen(context));
    } else if (key == LogicalKeyboardKey.escape &&
        widget.view.isFullscreen(context)) {
      _do(() => widget.view.toggleFullscreen(context));
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Future<void> _back() async {
    if (widget.view.isFullscreen(context)) {
      await widget.view.toggleFullscreen(context);
    } else {
      await Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      // The video is dark whatever the app's theme is, also over the full screen.
      data: darkTheme,
      child: Focus(
        autofocus: true,
        onKeyEvent: _onKey,
        child: MouseRegion(
          onHover: (_) => _poke(),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _toggleShown,
            child: ListenableBuilder(
              listenable: Listenable.merge([_player, _player.engine.status]),
              builder: (context, _) => Stack(
                children: [
                  if (_player.opening || _player.engine.status.value.buffering)
                    const Center(child: CircularProgressIndicator()),
                  IgnorePointer(
                    ignoring: !_shown,
                    child: AnimatedOpacity(
                      opacity: _shown ? 1 : 0,
                      duration: const Duration(milliseconds: 200),
                      child: _bars(context),
                    ),
                  ),
                  SkipButton(player: _player),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _bars(BuildContext context) => DecoratedBox(
    // Shading top and bottom keeps the controls readable over a bright picture.
    decoration: const BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color(0x99000000),
          Color(0x00000000),
          Color(0x00000000),
          Color(0x99000000),
        ],
        stops: [0, 0.25, 0.75, 1],
      ),
    ),
    child: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(Spacing.small),
        child: Column(
          children: [
            _top(context),
            const Spacer(),
            _middle(context),
            const Spacer(),
            _bottom(context),
          ],
        ),
      ),
    ),
  );

  Widget _top(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Row(
      children: [
        IconButton(
          icon: const BackButtonIcon(),
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          onPressed: _back,
        ),
        const SizedBox(width: Spacing.small),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.title,
                style: text.titleMedium,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (widget.subheading case final subheading?)
                Text(
                  subheading,
                  style: text.bodySmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
            ],
          ),
        ),
        if (_player.audio.length > 1) _audioMenu(context),
        if (_player.subtitles.isNotEmpty) _subtitleMenu(context),
        QualityMenu(
          chosen: _player.mediaServers.maxBitrate,
          onOpened: () => _hide?.cancel(),
          onCanceled: _poke,
          onChosen: (bitrate) => _do(() => _player.chooseQuality(bitrate)),
        ),
      ],
    );
  }

  Widget _audioMenu(BuildContext context) {
    final tracks = _player.audio;
    return PopupMenuButton<int>(
      tooltip: context.t('player.audio'),
      icon: const Icon(Icons.audiotrack),
      onOpened: () => _hide?.cancel(),
      onCanceled: _poke,
      onSelected: (chosen) => _do(() => _player.chooseAudio(tracks[chosen])),
      itemBuilder: (context) => [
        for (final (number, track) in tracks.indexed)
          CheckedPopupMenuItem(
            value: number,
            checked: track.index == _player.audioIndex,
            child: Text(track.title),
          ),
      ],
    );
  }

  Widget _subtitleMenu(BuildContext context) {
    final tracks = _player.subtitles;
    const off = -1;
    return PopupMenuButton<int>(
      tooltip: context.t('player.subtitles'),
      icon: const Icon(Icons.subtitles),
      onOpened: () => _hide?.cancel(),
      onCanceled: _poke,
      onSelected: (chosen) => _do(
        () => _player.chooseSubtitle(chosen == off ? null : tracks[chosen]),
      ),
      itemBuilder: (context) => [
        CheckedPopupMenuItem(
          value: off,
          checked: _player.subtitleIndex == null,
          child: Text(context.t('player.subtitles_off')),
        ),
        for (final (number, track) in tracks.indexed)
          CheckedPopupMenuItem(
            value: number,
            checked: track.index == _player.subtitleIndex,
            child: Text(track.title),
          ),
      ],
    );
  }

  Widget _middle(BuildContext context) {
    final status = _player.engine.status.value;
    final ready = _player.playback != null && !_player.opening;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        IconButton(
          iconSize: 36,
          icon: const Icon(Icons.replay_10),
          tooltip: context.t('player.back_10'),
          onPressed: ready
              ? () => _do(() => _player.seekBy(-PlayerControls.back))
              : null,
        ),
        const SizedBox(width: Spacing.large),
        IconButton.filled(
          iconSize: 48,
          icon: Icon(status.playing ? Icons.pause : Icons.play_arrow),
          tooltip: context.t(status.playing ? 'player.pause' : 'player.play'),
          onPressed: ready ? () => _do(_player.playOrPause) : null,
        ),
        const SizedBox(width: Spacing.large),
        IconButton(
          iconSize: 36,
          icon: const Icon(Icons.forward_30),
          tooltip: context.t('player.forward_30'),
          onPressed: ready
              ? () => _do(() => _player.seekBy(PlayerControls.ahead))
              : null,
        ),
      ],
    );
  }

  Widget _bottom(BuildContext context) {
    final length = _player.length;
    final at = _dragged == null
        ? _player.position
        : Duration(milliseconds: _dragged!.round());
    final fullscreen = widget.view.isFullscreen(context);
    final end = length?.inMilliseconds.toDouble() ?? 0;
    return Row(
      children: [
        Text(durationText(at)),
        Expanded(
          child: Slider(
            value: end > 0 ? at.inMilliseconds.toDouble().clamp(0, end) : 0,
            max: end > 0 ? end : 1,
            onChangeStart: (_) => _hide?.cancel(),
            onChanged: end > 0
                ? (value) => setState(() => _dragged = value)
                : null,
            onChangeEnd: (value) {
              setState(() => _dragged = null);
              _do(() => _player.seek(Duration(milliseconds: value.round())));
            },
            semanticFormatterCallback: (value) => context.t('player.position', {
              'position': durationText(Duration(milliseconds: value.round())),
              'length': durationText(length ?? Duration.zero),
            }),
          ),
        ),
        Text(durationText(length ?? Duration.zero)),
        IconButton(
          icon: Icon(fullscreen ? Icons.fullscreen_exit : Icons.fullscreen),
          tooltip: context.t(
            fullscreen ? 'player.exit_fullscreen' : 'player.fullscreen',
          ),
          onPressed: () => _do(() => widget.view.toggleFullscreen(context)),
        ),
      ],
    );
  }
}
