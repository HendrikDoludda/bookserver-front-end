import 'dart:async';

import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/duration_text.dart';
import 'package:bookserver/ui/platform.dart';
import 'package:bookserver/ui/player/chapters.dart';
import 'package:bookserver/ui/player/player_controller.dart';
import 'package:bookserver/ui/player/info_panel.dart';
import 'package:bookserver/ui/player/player_menu.dart';
import 'package:bookserver/data/watch_room.dart';
import 'package:bookserver/ui/player/room_panel.dart';
import 'package:bookserver/ui/player/seek_bar.dart';
import 'package:bookserver/ui/player/skip_button.dart';
import 'package:bookserver/ui/player/slow_notice.dart';
import 'package:bookserver/ui/player/tracks_panel.dart';
import 'package:bookserver/ui/player/video_engine.dart';
import 'package:bookserver/ui/preferences_scope.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// The player's own controls over the video, the same in place and over the full screen: Back
/// and the title, the chapters, the Audio & subtitles panel, the ⋮ menu, play and pause with a
/// jump back and ahead, the bar to seek with, the sound and full screen. They hide while the video plays
/// untouched; Skip shows while an intro or the credits run.
class PlayerControls extends StatefulWidget {
  const PlayerControls({
    super.key,
    required this.player,
    required this.view,
    required this.title,
    this.subheading,
    this.room,
    this.onLeaveRoom,
  });

  final PlayerController player;
  final VideoView view;
  final String title;

  /// A line under the title, such as an episode's number and name.
  final String? subheading;

  /// The watch room the player plays in, shown as a chip; its panel's Leave calls [onLeaveRoom].
  final RoomConnection? room;
  final VoidCallback? onLeaveRoom;

  static const hideAfter = Duration(seconds: 3);
  static const back = Duration(seconds: 10);
  static const ahead = Duration(seconds: 30);

  /// How far ↑ and ↓ change the sound level.
  static const volumeStep = 0.05;

  @override
  State<PlayerControls> createState() => _PlayerControlsState();
}

class _PlayerControlsState extends State<PlayerControls> {
  var _shown = true;
  var _playing = false;
  Timer? _hide;

  /// The bar's place while it is dragged.
  Duration? _dragged;

  /// The item whose end the user turned Next episode's count down off at.
  String? _countdownCancelledFor;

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

  /// Opens a panel over the video, the controls held while it is open.
  Future<void> _openPanel(
    Future<void> Function(BuildContext, PlayerController) show,
  ) async {
    _hide?.cancel();
    await show(context, _player);
    if (mounted) {
      _poke();
    }
  }

  /// Keeps the sound level on the device for the next video; the mute is not kept.
  void _keepVolume() =>
      unawaited(PreferencesScope.read(context).setVideoVolume(_player.volume));

  void _changeVolume(double by) {
    _do(() => _player.setVolume(_player.volume + by));
    _keepVolume();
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
    } else if (key == LogicalKeyboardKey.arrowUp) {
      _changeVolume(PlayerControls.volumeStep);
    } else if (key == LogicalKeyboardKey.arrowDown) {
      _changeVolume(-PlayerControls.volumeStep);
    } else if (key == LogicalKeyboardKey.keyM) {
      _do(_player.toggleMute);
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
          // The pointer hides with the controls and comes back with them on the next move.
          cursor: _shown ? MouseCursor.defer : SystemMouseCursors.none,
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
                  SlowNoticeCard(player: _player),
                  SkipButton(
                    player: _player,
                    countdown: _countdownCancelledFor != _player.item.id,
                    onCancelCountdown: () => setState(
                      () => _countdownCancelledFor = _player.item.id,
                    ),
                  ),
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
        if (widget.room case final room?)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Spacing.small),
            child: RoomChip(
              room: room,
              onPressed: () => _openPanel(
                (context, _) => showRoomPanel(
                  context,
                  room,
                  onLeave: widget.onLeaveRoom ?? () {},
                ),
              ),
            ),
          ),
        if (_player.chapters.length > 1)
          IconButton(
            icon: const Icon(Icons.list),
            tooltip: context.t('player.chapters'),
            onPressed: () => _openPanel(showChaptersPanel),
          ),
        if (_player.playback != null)
          IconButton(
            icon: const Icon(Icons.subtitles),
            tooltip: context.t('player.audio_subtitles'),
            onPressed: () => _openPanel(showTracksPanel),
          ),
        PlayerMenu(
          player: _player,
          onOpen: () => _hide?.cancel(),
          onClose: _poke,
          onVersion: (id) => _do(() => _player.chooseVersion(id)),
          onQuality: (bitrate) => _do(() => _player.chooseQuality(bitrate)),
          // A room plays everyone at the normal speed.
          onRate: widget.room == null
              ? (rate) => _do(() => _player.setRate(rate))
              : null,
          onInfo: () => _openPanel(showInfoPanel),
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
    final at = _dragged ?? _player.position;
    final fullscreen = widget.view.isFullscreen(context);
    return Row(
      children: [
        Text(durationText(at)),
        Expanded(
          child: SeekBar(
            player: _player,
            position: at,
            dragging: _dragged != null,
            onChangeStart: () => _hide?.cancel(),
            onChanged: (to) => setState(() => _dragged = to),
            onChangeEnd: (to) {
              setState(() => _dragged = null);
              _do(() => _player.seek(to));
            },
          ),
        ),
        Text(durationText(length ?? Duration.zero)),
        _sound(context),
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

  /// The sound: beside the bar on a desktop; on a phone or a tablet, whose own buttons set the
  /// sound, behind a button that opens it.
  Widget _sound(BuildContext context) {
    final controls = _VolumeControls(
      player: _player,
      onDragStart: () => _hide?.cancel(),
      onDragEnd: () {
        _poke();
        _keepVolume();
      },
      onMute: () => _do(_player.toggleMute),
    );
    if (!isPhoneOrTablet()) {
      return controls;
    }
    return MenuAnchor(
      onOpen: () => _hide?.cancel(),
      onClose: _poke,
      menuChildren: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Spacing.small),
          child: controls,
        ),
      ],
      builder: (context, menu, _) => IconButton(
        icon: Icon(_volumeIcon(_player)),
        tooltip: context.t('player.volume'),
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
      ),
    );
  }
}

IconData _volumeIcon(PlayerController player) => player.silent
    ? Icons.volume_off
    : player.volume < 0.5
    ? Icons.volume_down
    : Icons.volume_up;

/// Mute and the sound level's slider, which shows 0 while muted and unmutes when moved.
class _VolumeControls extends StatelessWidget {
  const _VolumeControls({
    required this.player,
    required this.onDragStart,
    required this.onDragEnd,
    required this.onMute,
  });

  final PlayerController player;
  final VoidCallback onDragStart;
  final VoidCallback onDragEnd;
  final VoidCallback onMute;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    // Opened from a menu, it is outside the controls' own rebuilds.
    listenable: player,
    builder: (context, _) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          icon: Icon(_volumeIcon(player)),
          tooltip: context.t(player.silent ? 'player.unmute' : 'player.mute'),
          onPressed: onMute,
        ),
        SizedBox(
          width: Widths.volumeSlider,
          child: Slider(
            value: player.muted ? 0 : player.volume,
            onChangeStart: (_) => onDragStart(),
            onChanged: (level) => unawaited(player.setVolume(level)),
            onChangeEnd: (_) => onDragEnd(),
            semanticFormatterCallback: (level) => context.t(
              'player.volume_level',
              {'level': context.number((level * 100).round())},
            ),
          ),
        ),
      ],
    ),
  );
}
