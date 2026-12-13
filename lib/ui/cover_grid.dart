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

  @override
  Widget build(BuildContext context) {
    final padding =
        MediaQuery.paddingOf(context) + const EdgeInsets.all(Spacing.medium);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.max(0.0, constraints.maxWidth - padding.horizontal);
        final (:columns, :rowHeight) = _gridShape(context, width, withDetail);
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
  });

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
    final (:columns, :rowHeight) = _gridShape(
      context,
      width,
      section.withDetail,
    );
    return SliverGrid.builder(
      gridDelegate: _gridDelegate(columns, rowHeight),
      itemCount: section.itemCount,
      itemBuilder: section.itemBuilder,
    );
  }
}

/// A heading and the cover cards under it, for [CoverSections].
class CoverSection {
  const CoverSection({
    required this.title,
    required this.itemCount,
    required this.itemBuilder,
    this.withDetail = false,
  });

  final String title;
  final int itemCount;

  /// Builds the card at an index: a [CoverCard].
  final IndexedWidgetBuilder itemBuilder;

  /// Whether the cards show a [CoverCard.detail] under their name, which every card gets room for.
  final bool withDetail;
}

/// How many columns cards get in [width], none wider than [Covers.maxTileWidth], and how tall a row
/// of them is — with room for a detail line when [withDetail].
({int columns, double rowHeight}) _gridShape(
  BuildContext context,
  double width,
  bool withDetail,
) {
  final textHeight =
      _heightOfLines(
        context,
        CoverGrid.nameLines,
        DefaultTextStyle.of(context).style,
      ) +
      (withDetail ? _heightOfLines(context, 1, _detailStyle(context)) : 0);
  final columns = math.max(
    1,
    ((width + Spacing.medium) / (Covers.maxTileWidth + Spacing.medium)).ceil(),
  );
  final cardWidth = (width - Spacing.medium * (columns - 1)) / columns;
  final coverWidth = math.max(0.0, cardWidth - 2 * _cardInset);
  // Flutter's grid layouts make a tile's height either fixed or a share of its width; a card is
  // both: its cover grows with the width, its name doesn't.
  return (
    columns: columns,
    rowHeight:
        2 * _cardInset +
        coverWidth / Covers.aspectRatio +
        Spacing.small +
        textHeight,
  );
}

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
/// user has read along its bottom edge, or a check once they finished.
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

  @override
  Widget build(BuildContext context) {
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
                        cover,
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
