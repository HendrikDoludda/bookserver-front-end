import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// A row of a media server's movies, shows or episodes: the heading [titleKey] over cards
/// [cardWidth] wide to scroll sideways. It loads once [loadsWith] is there and again each time that
/// is another object — what the page around it loads, null while it does. With nothing in it, or
/// when it fails, it shows nothing and takes no room.
class MediaRow<T> extends StatefulWidget {
  const MediaRow({
    super.key,
    required this.titleKey,
    required this.loadsWith,
    required this.load,
    required this.cardWidth,
    required this.aspectRatio,
    required this.cardBuilder,
    this.padding = const EdgeInsets.only(top: Spacing.small),
  });

  final String titleKey;
  final Object? loadsWith;
  final Future<List<T>> Function() load;
  final double cardWidth;

  /// Of the cards' pictures.
  final double aspectRatio;
  final Widget Function(BuildContext context, T item) cardBuilder;
  final EdgeInsets padding;

  @override
  State<MediaRow<T>> createState() => _MediaRowState<T>();
}

class _MediaRowState<T> extends State<MediaRow<T>> {
  List<T>? _items;

  /// Counts the loads asked for: an answer to any but the last one is out of date.
  var _loads = 0;

  @override
  void initState() {
    super.initState();
    if (widget.loadsWith != null) {
      _load();
    }
  }

  @override
  void didUpdateWidget(MediaRow<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.loadsWith != null &&
        !identical(oldWidget.loadsWith, widget.loadsWith)) {
      _load();
    }
  }

  Future<void> _load() async {
    final load = ++_loads;
    List<T>? items;
    try {
      items = await widget.load();
    } on Exception {
      // Left out: the page around it says why the server fails.
      items = null;
    }
    if (mounted && load == _loads) {
      setState(() => _items = items);
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    if (items == null || items.isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: widget.padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.small,
        children: [
          Semantics(
            header: true,
            child: Text(
              context.t(widget.titleKey),
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          SizedBox(
            height: coverCardHeight(
              context,
              width: widget.cardWidth,
              aspectRatio: widget.aspectRatio,
              withDetail: true,
            ),
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(width: Spacing.medium),
              itemBuilder: (context, index) => SizedBox(
                width: widget.cardWidth,
                child: widget.cardBuilder(context, items[index]),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
