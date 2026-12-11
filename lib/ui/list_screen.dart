import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/notice.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// A screen of a list from the server: progress while it loads, the reason it didn't load with
/// Reload under it — or what [failureBuilder] makes of them — a notice when it's empty, and Reload
/// in the app bar unless [reloadInAppBar] is false. A [sidebar] sits beside the list in a wide
/// window and over it in a narrow one.
class ListScreen<T> extends StatefulWidget {
  const ListScreen({
    super.key,
    required this.title,
    required this.load,
    required this.builder,
    required this.emptyKey,
    required this.reloadKey,
    this.emptyAction,
    this.emptyHeader,
    this.buildEmpty = false,
    this.reloadInAppBar = true,
    this.actions = const [],
    this.sidebar,
    this.reloadOn,
    this.failureBuilder,
  });

  final String title;

  /// Loads the list: once when the screen opens, and again at every Reload.
  final Future<List<T>> Function() load;

  /// Shows the list once it has loaded with at least one entry.
  final Widget Function(BuildContext context, List<T> items) builder;

  /// The text for an empty list.
  final String emptyKey;

  /// A button under that text, such as one that clears the filters that left the list empty.
  final Widget? emptyAction;

  /// What stays above that text, as [builder] puts it above a list's entries — what is known
  /// about the series whose books the list holds.
  final Widget? emptyHeader;

  /// Whether an empty list goes to [builder] as well, in place of the empty list's text — while
  /// the screen shows something else than the list, say.
  final bool buildEmpty;

  /// The text of the Reload buttons.
  final String reloadKey;

  /// Whether Reload is in the app bar too, not only under a failure.
  final bool reloadInAppBar;

  /// More app bar buttons, after Reload.
  final List<Widget> actions;

  /// A panel beside the list from [Breakpoints.sidebarBeside] wide, shown until its button hides
  /// it; narrower, a drawer its button opens over the list.
  final Widget? sidebar;

  /// Loads the list again whenever it notifies, as Reload does: the list on screen stays until
  /// the new one is in.
  final Listenable? reloadOn;

  /// Shows why the list didn't load, [text], with [reload], the button that loads it again, in
  /// place of the two alone in the middle of the screen.
  final Widget Function(BuildContext context, String text, Widget reload)?
  failureBuilder;

  @override
  State<ListScreen<T>> createState() => _ListScreenState<T>();
}

class _ListScreenState<T> extends State<ListScreen<T>> {
  var _loading = true;
  List<T>? _items;
  String? _errorKey;
  var _sidebarShown = true;

  /// Counts the loads asked for: an answer to any but the last one is out of date.
  var _loads = 0;

  @override
  void initState() {
    super.initState();
    widget.reloadOn?.addListener(_reload);
    _load();
  }

  @override
  void didUpdateWidget(ListScreen<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reloadOn != widget.reloadOn) {
      oldWidget.reloadOn?.removeListener(_reload);
      widget.reloadOn?.addListener(_reload);
    }
  }

  @override
  void dispose() {
    widget.reloadOn?.removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    setState(() => _loading = true);
    _load();
  }

  Future<void> _load() async {
    final load = ++_loads;
    try {
      final items = await widget.load();
      if (mounted && load == _loads) {
        setState(() {
          _items = items;
          _errorKey = null;
        });
      }
    } on Exception catch (error) {
      if (mounted && load == _loads) {
        setState(
          () => _errorKey = errorTextKey(error, CatalogScope.of(context)),
        );
      }
    } finally {
      if (mounted && load == _loads) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final sidebar = widget.sidebar;
    final beside =
        MediaQuery.sizeOf(context).width >= Breakpoints.sidebarBeside;
    final list = Stack(
      fit: StackFit.expand,
      children: [
        _content(context),
        if (_loading)
          const Align(
            alignment: Alignment.topCenter,
            child: LinearProgressIndicator(),
          ),
      ],
    );
    return Scaffold(
      appBar: AppBar(
        leading: sidebar == null ? null : _sidebarButtons(context, beside),
        leadingWidth: sidebar == null
            ? null
            : 2 * kMinInteractiveDimension + Spacing.small,
        title: Text(widget.title),
        actions: [
          if (widget.reloadInAppBar)
            // A button rather than pull-to-refresh, which a mouse can't do.
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: context.t(widget.reloadKey),
              onPressed: _loading ? null : _reload,
            ),
          ...widget.actions,
        ],
      ),
      drawer: sidebar != null && !beside ? Drawer(child: sidebar) : null,
      // Only the button opens the drawer: on iOS a drag from the left edge goes back.
      drawerEnableOpenDragGesture: false,
      body: sidebar != null && beside && _sidebarShown
          ? Row(
              children: [
                SizedBox(width: Widths.sidebar, child: sidebar),
                const VerticalDivider(),
                Expanded(child: list),
              ],
            )
          : list,
    );
  }

  /// Back, and the sidebar's button beside it: with a drawer, the app bar would otherwise show the
  /// drawer's button in place of Back.
  Widget _sidebarButtons(BuildContext context, bool beside) => Row(
    mainAxisAlignment: MainAxisAlignment.end,
    children: [
      if (Navigator.of(context).canPop()) const BackButton(),
      Builder(
        builder: (context) => IconButton(
          icon: const Icon(Icons.menu),
          tooltip: context.t('menu.libraries'),
          onPressed: beside
              ? () => setState(() => _sidebarShown = !_sidebarShown)
              : () => Scaffold.of(context).openDrawer(),
        ),
      ),
    ],
  );

  Widget _content(BuildContext context) {
    if (_errorKey case final errorKey?) {
      final text = context.t(errorKey);
      final reload = FilledButton.tonal(
        onPressed: _loading ? null : _reload,
        child: Text(context.t(widget.reloadKey)),
      );
      return widget.failureBuilder?.call(context, text, reload) ??
          Notice(
            text: text,
            color: Theme.of(context).colorScheme.error,
            action: reload,
          );
    }
    final empty = Notice(
      text: context.t(widget.emptyKey),
      action: widget.emptyAction,
    );
    return switch ((_items, widget.emptyHeader)) {
      (null, _) => const SizedBox.shrink(),
      (final items?, _) when widget.buildEmpty => widget.builder(
        context,
        items,
      ),
      ([], final header?) => _headed(context, header, empty),
      ([], null) => empty,
      (final items?, _) => widget.builder(context, items),
    };
  }

  /// [header] at the top, scrolling with [empty] in the space under it, as a cover grid's header
  /// lies above its cards.
  Widget _headed(BuildContext context, Widget header, Widget empty) {
    final padding =
        MediaQuery.paddingOf(context) + const EdgeInsets.all(Spacing.medium);
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: padding.copyWith(bottom: 0),
          sliver: SliverToBoxAdapter(child: header),
        ),
        SliverFillRemaining(hasScrollBody: false, child: empty),
      ],
    );
  }
}
