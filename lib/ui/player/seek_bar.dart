import 'dart:async';
import 'dart:math' as math;

import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/duration_text.dart';
import 'package:bookserver/ui/player/chapters.dart';
import 'package:bookserver/ui/player/player_controller.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// The bar to seek with, notched at the chapters. While a mouse points at it, or it is dragged, a
/// bubble over it shows the time there and, once the pointer rests, the picture there — only for
/// a file the server sends as it is.
class SeekBar extends StatefulWidget {
  const SeekBar({
    super.key,
    required this.player,
    required this.position,
    required this.dragging,
    required this.onChangeStart,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final PlayerController player;

  /// Where the bar shows the item to be: where it plays, or where it is dragged to.
  final Duration position;
  final bool dragging;
  final VoidCallback onChangeStart;
  final ValueChanged<Duration> onChanged;
  final ValueChanged<Duration> onChangeEnd;

  /// How long the pointer rests before the preview goes there: moving along the bar asks for
  /// no picture on the way.
  static const rest = Duration(milliseconds: 150);

  @override
  State<SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<SeekBar> {
  /// Where the mouse points along the bar, while it does.
  double? _hovered;
  Timer? _resting;

  // Named as Material's defaults, so the track's ends are known to map the pointer to a time.
  static const _thumb = RoundSliderThumbShape();
  static const _overlay = RoundSliderOverlayShape();

  /// How far the track starts in from each end of the bar.
  static final _inset =
      math.max(
        _thumb.getPreferredSize(true, false).width,
        _overlay.getPreferredSize(true, false).width,
      ) /
      2;

  PlayerController get _player => widget.player;

  @override
  void didUpdateWidget(SeekBar old) {
    super.didUpdateWidget(old);
    if (widget.dragging && widget.position != old.position) {
      _restAt(widget.position);
    } else if (!widget.dragging && old.dragging) {
      _resting?.cancel();
    }
  }

  @override
  void dispose() {
    _resting?.cancel();
    super.dispose();
  }

  void _restAt(Duration at) {
    _resting?.cancel();
    if (_player.previews) {
      _resting = Timer(SeekBar.rest, () => unawaited(_player.previewAt(at)));
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final length = _player.length;
      final end = length?.inMilliseconds ?? 0;
      final track = math.max(0.0, constraints.maxWidth - 2 * _inset);
      Duration timeAt(double x) => Duration(
        milliseconds: (((x - _inset) / track).clamp(0.0, 1.0) * end).round(),
      );
      double xOf(Duration at) =>
          _inset + (end > 0 ? at.inMilliseconds / end : 0) * track;
      final pointed = switch (_hovered) {
        _ when end <= 0 || track <= 0 => null,
        _ when widget.dragging => widget.position,
        final x? => timeAt(x),
        null => null,
      };
      return Stack(
        clipBehavior: Clip.none,
        children: [
          MouseRegion(
            onHover: (event) {
              if (end <= 0 || track <= 0) {
                return;
              }
              setState(() => _hovered = event.localPosition.dx);
              _restAt(timeAt(event.localPosition.dx));
            },
            onExit: (_) {
              _resting?.cancel();
              setState(() => _hovered = null);
            },
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                thumbShape: _thumb,
                overlayShape: _overlay,
                trackShape: ChapterTrackShape(
                  marks: chapterMarks(_player.chapters, length),
                  color: Theme.of(context).colorScheme.scrim,
                ),
              ),
              child: Slider(
                value: end > 0
                    ? widget.position.inMilliseconds.clamp(0, end).toDouble()
                    : 0,
                max: end > 0 ? end.toDouble() : 1,
                onChangeStart: (_) => widget.onChangeStart(),
                onChanged: end > 0
                    ? (value) => widget.onChanged(
                        Duration(milliseconds: value.round()),
                      )
                    : null,
                onChangeEnd: (value) =>
                    widget.onChangeEnd(Duration(milliseconds: value.round())),
                semanticFormatterCallback: (value) =>
                    context.t('player.position', {
                      'position': durationText(
                        Duration(milliseconds: value.round()),
                      ),
                      'length': durationText(length ?? Duration.zero),
                    }),
              ),
            ),
          ),
          if (pointed != null)
            Positioned(
              left: (xOf(pointed) - Covers.seekPreviewWidth / 2).clamp(
                0,
                math.max(0, constraints.maxWidth - Covers.seekPreviewWidth),
              ),
              top: 0,
              width: Covers.seekPreviewWidth,
              // Its bottom on the bar's top, so the finger dragging leaves it in sight.
              child: FractionalTranslation(
                translation: const Offset(0, -1),
                child: IgnorePointer(
                  child: _Bubble(player: _player, at: pointed),
                ),
              ),
            ),
        ],
      );
    },
  );
}

/// The picture at a place on the bar, once the preview shows one, over the time there.
class _Bubble extends StatelessWidget {
  const _Bubble({required this.player, required this.at});

  final PlayerController player;
  final Duration at;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ExcludeSemantics(
      // The bar itself reads out where it is.
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ValueListenableBuilder(
            valueListenable: player.previewShown,
            builder: (context, shown, _) => switch ((shown, player.preview)) {
              (_?, final preview?) when player.previews => ClipRRect(
                borderRadius: BorderRadius.circular(Spacing.small),
                child: AspectRatio(
                  aspectRatio: Covers.videoAspectRatio,
                  child: preview.view(),
                ),
              ),
              _ => const SizedBox.shrink(),
            },
          ),
          const SizedBox(height: Spacing.small),
          DecoratedBox(
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(Spacing.small),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: Spacing.small,
                vertical: Spacing.small / 2,
              ),
              child: Text(durationText(at), style: theme.textTheme.labelLarge),
            ),
          ),
        ],
      ),
    );
  }
}
