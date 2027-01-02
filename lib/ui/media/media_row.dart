import 'package:bookserver/data/media/media_servers_controller.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/cover_grid.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// A row of a media server's movies, shows or episodes on Home: the heading [titleKey] over cards
/// [cardWidth] wide to scroll sideways. It loads as it shows and again each time the server's
/// [libraries] load, as they do when Home comes back on top; with nothing in it, or when it fails,
/// it shows nothing.
class MediaRow<T> extends StatefulWidget {
  const MediaRow({
    super.key,
    required this.titleKey,
    required this.libraries,
    required this.load,
    required this.cardWidth,
    required this.aspectRatio,
    required this.cardBuilder,
  });

  final String titleKey;
  final MediaLibraries libraries;
  final Future<List<T>> Function() load;
  final double cardWidth;

  /// Of the cards' pictures.
  final double aspectRatio;
  final Widget Function(BuildContext context, T item) cardBuilder;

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
    // While the libraries load, their end loads it.
    if (!widget.libraries.loading) {
      _load();
    }
  }

  @override
  void didUpdateWidget(MediaRow<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.libraries, widget.libraries) &&
        !widget.libraries.loading) {
      _load();
    }
  }

  Future<void> _load() async {
    final load = ++_loads;
    List<T>? items;
    try {
      items = await widget.load();
    } on Exception {
      // Left out: the libraries under it say why the server fails.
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
      padding: const EdgeInsets.only(top: Spacing.small),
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
