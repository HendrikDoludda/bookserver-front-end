import 'dart:math' as math;

import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Cover cards in a grid: as many columns as the width takes, none wider than
/// [Covers.maxTileWidth]; a [header] above them, if given, scrolls with them. A grid without a
/// header jumps to a card through its [controller]. [instead] shows under the header in place of
/// the cards.
class CoverGrid extends StatelessWidget {
  const CoverGrid({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.withDetail = false,
    this.header,
    this.controller,
    this.instead,
    this.aspectRatio = Covers.aspectRatio,
  }) : assert(
         header == null || controller == null,
         "a grid with a header can't jump to a card",
       );

  /// The lines a card's name gets; a longer one ends in "…".
  static const nameLines = 2;

  final int itemCount;

  /// Builds the card at an index: a [CoverCard].
  final IndexedWidgetBuilder itemBuilder;

  /// Whether the cards show a [CoverCard.detail] under their name, which every card gets room for.
  final bool withDetail;

  final Widget? header;

  final CoverGridController? controller;

  /// A sliver to show in place of the cards, such as another tab's; the header stays in the same
  /// scroll view, which keeps its offset.
  final Widget? instead;

  /// The shape of the cards' covers, width over height: each row has room for it.
  final double aspectRatio;

  @override
  Widget build(BuildContext context) {
    final padding =
        MediaQuery.paddingOf(context) + const EdgeInsets.all(Spacing.medium);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.max(0.0, constraints.maxWidth - padding.horizontal);
        final (:columns, :rowHeight) = _gridShape(
          context,
          width,
          withDetail,
          aspectRatio,
        );
        controller
          ?.._columns = columns
          .._rowStride = rowHeight + Spacing.medium;
        final header = this.header;
        return CustomScrollView(
          controller: controller,
          slivers: [
            if (header != null)
              SliverPadding(
                padding: padding.copyWith(bottom: 0),
                sliver: SliverToBoxAdapter(child: header),
              ),
            SliverPadding(
              padding: header == null
                  ? padding
                  : padding.copyWith(top: Spacing.large),
              sliver:
                  instead ??
                  SliverGrid.builder(
                    gridDelegate: _gridDelegate(columns, rowHeight),
                    itemCount: itemCount,
                    itemBuilder: itemBuilder,
                  ),
            ),
          ],
        );
      },
    );
  }
}

/// Cover cards laid out as a [CoverGrid] lays out its own, as one sliver of a scroll view that
/// holds more, such as Home's page once media servers show.
class SliverCoverGrid extends StatelessWidget {
  const SliverCoverGrid({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.withDetail = false,
    this.aspectRatio = Covers.aspectRatio,
  });

  /// The shape of the cards' covers, width over height.
  final double aspectRatio;

  final int itemCount;

  /// Builds the card at an index: a [CoverCard].
  final IndexedWidgetBuilder itemBuilder;

  /// Whether the cards show a [CoverCard.detail] under their name, which every card gets room for.
  final bool withDetail;

  @override
  Widget build(BuildContext context) => SliverLayoutBuilder(
    builder: (context, constraints) {
      final (:columns, :rowHeight) = _gridShape(
        context,
        constraints.crossAxisExtent,
        withDetail,
        aspectRatio,
      );
      return SliverGrid.builder(
        gridDelegate: _gridDelegate(columns, rowHeight),
        itemCount: itemCount,
        itemBuilder: itemBuilder,
      );
    },
  );
}

/// The room around a scroll view of cover cards: the screen's safe area, and a gap.
EdgeInsets coverPagePadding(BuildContext context) =>
    MediaQuery.paddingOf(context) + const EdgeInsets.all(Spacing.medium);

/// Groups of cover cards, each under its heading, one after the other in one scrolling list, each
/// group's cards laid out as a [CoverGrid] lays out its own. A group without cards is left out.
class CoverSections extends StatelessWidget {
  const CoverSections({super.key, required this.sections});

  final List<CoverSection> sections;

  @override
  Widget build(BuildContext context) {
    final padding =
        MediaQuery.paddingOf(context) + const EdgeInsets.all(Spacing.medium);
    final headingStyle = Theme.of(context).textTheme.titleMedium;
    final shown = [
      for (final section in sections)
        if (section.itemCount > 0) section,
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.max(0.0, constraints.maxWidth - padding.horizontal);
        return CustomScrollView(
          slivers: [
            for (final (index, section) in shown.indexed) ...[
              SliverPadding(
                padding: padding.copyWith(
                  top: index == 0 ? padding.top : Spacing.large,
                  bottom: Spacing.small,
                ),
                sliver: SliverToBoxAdapter(
                  child: Semantics(
                    header: true,
                    child: Text(section.title, style: headingStyle),
                  ),
                ),
              ),
              SliverPadding(
                padding: padding.copyWith(
                  top: 0,
                  bottom: index == shown.length - 1 ? padding.bottom : 0,
                ),
                sliver: _sectionGrid(context, width, section),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _sectionGrid(
    BuildContext context,
    double width,
    CoverSection section,
  ) {
    if (section.rows) {
      return SliverList.builder(
        itemCount: section.itemCount,
        itemBuilder: section.itemBuilder,
      );
    }
    final (:columns, :rowHeight) = _gridShape(
      context,
      width,
      section.withDetail,
      section.aspectRatio,
    );
    return SliverGrid.builder(
      gridDelegate: _gridDelegate(columns, rowHeight),
      itemCount: section.itemCount,
      itemBuilder: section.itemBuilder,
    );
  }
}

/// A heading and the cover cards under it, for [CoverSections] — or rows, one under the other.
class CoverSection {
  const CoverSection({
    required this.title,
    required this.itemCount,
    required this.itemBuilder,
    this.withDetail = false,
    this.aspectRatio = Covers.aspectRatio,
  }) : rows = false;

  /// A heading and the rows [itemBuilder] builds under it, such as tracks.
  const CoverSection.rows({
    required this.title,
    required this.itemCount,
    required this.itemBuilder,
  }) : withDetail = false,
       aspectRatio = Covers.aspectRatio,
       rows = true;

  /// Whether the section holds rows, not cards.
  final bool rows;

  final String title;
  final int itemCount;

  /// The shape of the cards' covers, width over height.
  final double aspectRatio;

  /// Builds the card at an index: a [CoverCard].
  final IndexedWidgetBuilder itemBuilder;

  /// Whether the cards show a [CoverCard.detail] under their name, which every card gets room for.
  final bool withDetail;
}

/// How many columns cards get in [width], none wider than [Covers.maxTileWidth], and how tall a row
/// of them is, their covers of [aspectRatio] — with room for a detail line when [withDetail].
({int columns, double rowHeight}) _gridShape(
  BuildContext context,
  double width,
  bool withDetail,
  double aspectRatio,
) {
  final columns = math.max(
    1,
    ((width + Spacing.medium) / (Covers.maxTileWidth + Spacing.medium)).ceil(),
  );
  final cardWidth = (width - Spacing.medium * (columns - 1)) / columns;
  // Flutter's grid layouts make a tile's height either fixed or a share of its width; a card is
  // both: its cover grows with the width, its name doesn't.
  return (
    columns: columns,
    rowHeight: coverCardHeight(
      context,
      width: cardWidth,
      aspectRatio: aspectRatio,
      withDetail: withDetail,
    ),
  );
}

/// How tall a [CoverCard] [width] wide is, its cover of [aspectRatio], with room for a detail line
/// when [withDetail]: a [CoverGrid]'s row, or a card in a row of its own.
double coverCardHeight(
  BuildContext context, {
  required double width,
  double aspectRatio = Covers.aspectRatio,
  bool withDetail = false,
}) =>
    2 * _cardInset +
    math.max(0.0, width - 2 * _cardInset) / aspectRatio +
    Spacing.small +
    _heightOfLines(
      context,
      CoverGrid.nameLines,
      DefaultTextStyle.of(context).style,
    ) +
    (withDetail ? _heightOfLines(context, 1, _detailStyle(context)) : 0);

/// The room between a card's edge and its cover and name: its border, then a gap.
const _cardInset = Borders.card + Spacing.small;

SliverGridDelegate _gridDelegate(int columns, double rowHeight) =>
    SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: columns,
      mainAxisSpacing: Spacing.medium,
      crossAxisSpacing: Spacing.medium,
      mainAxisExtent: rowHeight,
    );

/// Scrolls a [CoverGrid] without a header to a card by its index. The grid tells it its columns
/// and the height of a row whenever it lays out, so a jump fits the grid's width at the time.
class CoverGridController extends ScrollController {
  var _columns = 1;

  /// A row's height and the gap under it.
  var _rowStride = 0.0;

  /// Scrolls the row of card [index] to where the first row starts, or as far as the grid scrolls.
  void jumpToIndex(int index) {
    if (!hasClients) {
      return;
    }
    jumpTo(
      math.min((index ~/ _columns) * _rowStride, position.maxScrollExtent),
    );
  }
}

/// A cover with its name under it, and a detail under that if given, on a card bordered in the
/// highlight and tapped as one button: a library, a series or a book. The cover shows how far the
/// user has read along its bottom edge, or a check once they finished, and an [action] if given.
class CoverCard extends StatelessWidget {
  const CoverCard({
    super.key,
    required this.cover,
    required this.name,
    required this.onTap,
    this.detail,
    this.progress,
    this.finished = false,
    this.onLongPress,
    this.badge,
    this.finishedLabel,
    this.button = true,
    this.action,
    this.coverAspectRatio = Covers.aspectRatio,
  });

  /// The cover, as wide as the card inside its border and padding.
  final Widget cover;
  final String name;

  /// What a tap does; null shows the card can't be tapped.
  final VoidCallback? onTap;

  /// Whether the card is something to tap at all; a person in a cast isn't, and reads as text.
  final bool button;

  /// One line under the name, such as how many books a series holds; its [CoverGrid] needs
  /// `withDetail`.
  final String? detail;

  /// How far the user has read, from 0 to 1; null shows no bar.
  final double? progress;

  /// Whether the user finished it, which shows a check in place of the bar.
  final bool finished;

  /// What a screen reader says of the check; a book's "Read" when null.
  final String? finishedLabel;

  /// What a long press or a right click does, such as a menu of the card's actions.
  final VoidCallback? onLongPress;

  /// A mark on the cover's top left, such as whether a book is downloaded; null for none.
  final Widget? badge;

  /// A round button on the cover's bottom right, such as Continue; null for none.
  final CardAction? action;

  /// The cover's width over its height with an [action], which the card then holds it to.
  final double coverAspectRatio;

  @override
  Widget build(BuildContext context) =>
      action == null ? _card(context) : _ActionCard(card: this);

  Widget _card(BuildContext context) {
    final detail = this.detail;
    final progress = this.progress;
    final badge = this.badge;
    final colors = Theme.of(context).colorScheme;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(Radii.card),
      side: BorderSide(color: colors.highlight, width: Borders.card),
    );
    return MergeSemantics(
      child: Semantics(
        button: button,
        enabled: button ? onTap != null : null,
        child: Material(
          color: colors.surfaceContainer,
          shape: shape,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Padding(
                padding: const EdgeInsets.all(_cardInset),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: Spacing.small,
                  children: [
                    Stack(
                      children: [
                        if (action == null)
                          cover
                        else
                          AspectRatio(
                            aspectRatio: coverAspectRatio,
                            child: cover,
                          ),
                        if (badge != null)
                          Positioned(
                            top: Spacing.small,
                            left: Spacing.small,
                            child: badge,
                          ),
                        if (finished)
                          Positioned(
                            top: Spacing.small,
                            right: Spacing.small,
                            child: FinishedCheck(
                              label:
                                  finishedLabel ?? context.t('browse.finished'),
                            ),
                          )
                        else if (progress != null)
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: ProgressBar(progress: progress),
                          ),
                      ],
                    ),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              name,
                              maxLines: CoverGrid.nameLines,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (detail != null)
                            Text(
                              detail,
                              style: _detailStyle(context),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              // Ink is drawn on the Material below a widget, where the cover would hide it.
              Positioned.fill(
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    customBorder: shape,
                    onTap: onTap,
                    onLongPress: onLongPress,
                    onSecondaryTap: onLongPress,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A round button on a card's cover beside the card's own tap, such as Continue.
class CardAction {
  const CardAction({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;

  /// Its tooltip, which a screen reader says.
  final String label;

  /// What a press does; the button shows a spinner and takes no press until it is done.
  final Future<void> Function() onPressed;
}

/// A [CoverCard] with its [CoverCard.action] over the cover's bottom right. While a mouse is
/// connected the action shows when the card is hovered or focused; without one it always shows.
class _ActionCard extends StatefulWidget {
  const _ActionCard({required this.card});

  final CoverCard card;

  @override
  State<_ActionCard> createState() => _ActionCardState();
}

class _ActionCardState extends State<_ActionCard> {
  var _hovered = false;
  var _focused = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.mouseTracker.addListener(_mouseChanged);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.mouseTracker.removeListener(_mouseChanged);
    super.dispose();
  }

  void _mouseChanged() => setState(() {});

  @override
  Widget build(BuildContext context) {
    // Not the focus highlight mode: a mouse click leaves that as a touch set it.
    final shown =
        _hovered ||
        _focused ||
        !WidgetsBinding.instance.mouseTracker.mouseIsConnected;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      includeSemantics: false,
      onFocusChange: (focused) => setState(() => _focused = focused),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        // Beside the card, not in it: inside, its ink would take the action's taps and its merged
        // semantics would swallow the action's own.
        child: Stack(
          fit: StackFit.expand,
          children: [
            widget.card._card(context),
            // Where the card lays its cover: as wide as the card inside its inset, at its ratio.
            Positioned(
              left: _cardInset,
              top: _cardInset,
              right: _cardInset,
              child: AspectRatio(
                aspectRatio: widget.card.coverAspectRatio,
                child: Align(
                  alignment: Alignment.bottomRight,
                  child: Padding(
                    padding: const EdgeInsets.all(Spacing.small),
                    child: AnimatedOpacity(
                      opacity: shown ? 1 : 0,
                      duration: Durations.short4,
                      // Hidden from sight only, never blocked: keys still reach it, and a screen
                      // reader on a desktop, which moves no pointer, still offers it.
                      alwaysIncludeSemantics: true,
                      child: CardActionButton(action: widget.card.action!),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// [action] as a round button in the highlight, such as a card's on its cover or a row's at its
/// end.
class CardActionButton extends StatefulWidget {
  const CardActionButton({super.key, required this.action});

  final CardAction action;

  @override
  State<CardActionButton> createState() => _CardActionButtonState();
}

class _CardActionButtonState extends State<CardActionButton> {
  var _busy = false;

  Future<void> _press() async {
    setState(() => _busy = true);
    try {
      await widget.action.onPressed();
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return IconButton.filled(
      tooltip: widget.action.label,
      onPressed: _busy ? null : _press,
      style: IconButton.styleFrom(
        backgroundColor: colors.highlight,
        foregroundColor: colors.onHighlight,
        disabledBackgroundColor: colors.highlight,
        disabledForegroundColor: colors.onHighlight,
      ),
      icon: _busy
          ? SizedBox.square(
              dimension: Covers.checkIcon,
              child: CircularProgressIndicator(
                strokeWidth: Covers.badgeRing,
                color: colors.onHighlight,
              ),
            )
          : Icon(widget.action.icon),
    );
  }
}

/// The check on a cover once the user finished what it shows; [label] is what a screen reader says.
class FinishedCheck extends StatelessWidget {
  const FinishedCheck({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: Covers.checkCircle,
      height: Covers.checkCircle,
      decoration: BoxDecoration(
        color: colors.highlight,
        shape: BoxShape.circle,
      ),
      child: Icon(
        Icons.check,
        size: Covers.checkIcon,
        color: colors.onHighlight,
        semanticLabel: label,
      ),
    );
  }
}

/// The bar along a cover's bottom edge: how far the user is, from 0 to 1.
class ProgressBar extends StatelessWidget {
  const ProgressBar({super.key, required this.progress});

  final double progress;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return LinearProgressIndicator(
      value: progress,
      color: colors.highlight,
      // Material's track, a mid gray, leaves the light theme's orange under the 3:1 a bar needs.
      backgroundColor: colors.surfaceContainerLowest,
    );
  }
}

/// What the card of a series or a library shows of its [count] books, [finished] of them read: a
/// bar while some are, the check once all are.
({double? progress, bool finished}) finishedShare(int finished, int count) {
  if (count > 0 && finished >= count) {
    return (progress: null, finished: true);
  }
  if (finished > 0) {
    return (progress: finished / count, finished: false);
  }
  return (progress: null, finished: false);
}

/// The style of a [CoverCard.detail]: smaller and quieter than the name.
TextStyle _detailStyle(BuildContext context) {
  final theme = Theme.of(context);
  return DefaultTextStyle.of(context).style
      .merge(theme.textTheme.bodySmall)
      .copyWith(color: theme.colorScheme.onSurfaceVariant);
}

/// How tall [lines] lines of text in [style] are, at the user's text size.
double _heightOfLines(BuildContext context, int lines, TextStyle style) {
  final painter = TextPainter(
    text: TextSpan(text: List.filled(lines, 'M').join('\n'), style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  final height = painter.height;
  painter.dispose();
  return height;
}
