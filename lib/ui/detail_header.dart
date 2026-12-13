import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// The top of a page about one thing: [picture], [pictureWidth] wide, beside [title] and
/// [details] under it — above them in a window narrower than [Breakpoints.coverBeside] — then
/// [heading] over a divider, or [tabs] in their place; neither, and the header ends there.
class DetailHeader extends StatelessWidget {
  const DetailHeader({
    super.key,
    required this.picture,
    required this.title,
    this.pictureWidth = Covers.maxTileWidth,
    this.details = const [],
    this.heading,
    this.tabs,
  });

  final Widget picture;
  final double pictureWidth;
  final String title;
  final List<Widget> details;
  final String? heading;

  /// Tabs that switch what shows under the header.
  final Widget? tabs;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final picture = SizedBox(width: pictureWidth, child: this.picture);
    final about = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Spacing.small,
      children: [
        Text(title, style: theme.textTheme.titleLarge),
        ...details,
      ],
    );
    final beside = MediaQuery.sizeOf(context).width >= Breakpoints.coverBeside;
    final heading = this.heading;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (beside)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Spacing.large,
            children: [
              picture,
              Expanded(child: about),
            ],
          )
        else
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Spacing.medium,
            children: [picture, about],
          ),
        if (tabs case final tabs?) ...[
          const SizedBox(height: Spacing.large),
          tabs,
        ] else if (heading != null) ...[
          const SizedBox(height: Spacing.large),
          Semantics(
            header: true,
            child: Text(heading, style: theme.textTheme.titleMedium),
          ),
          const Divider(),
        ],
      ],
    );
  }
}

const _expandableLines = 4;

/// A text cut to its first lines, with More to show it whole and Less to cut it again; a short one
/// shows whole, without either.
class ExpandableText extends StatefulWidget {
  const ExpandableText(this.text, {super.key});

  final String text;

  @override
  State<ExpandableText> createState() => _ExpandableTextState();
}

class _ExpandableTextState extends State<ExpandableText> {
  var _whole = false;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyMedium;
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(text: widget.text, style: style),
          maxLines: _expandableLines,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: constraints.maxWidth);
        final long = painter.didExceedMaxLines;
        painter.dispose();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.text,
              style: style,
              maxLines: _whole ? null : _expandableLines,
              overflow: _whole ? null : TextOverflow.ellipsis,
            ),
            if (long)
              TextButton(
                onPressed: () => setState(() => _whole = !_whole),
                child: Text(context.t(_whole ? 'browse.less' : 'browse.more')),
              ),
          ],
        );
      },
    );
  }
}
