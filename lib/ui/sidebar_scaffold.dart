import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// A screen with [title] and [actions] in its app bar over [body], and a [sidebar] beside the body
/// from [Breakpoints.sidebarBeside] wide, shown until its button hides it; narrower, a drawer its
/// button opens over the body.
class SidebarScaffold extends StatefulWidget {
  const SidebarScaffold({
    super.key,
    required this.title,
    required this.body,
    this.actions = const [],
    this.sidebar,
    this.bottom,
  });

  final String title;
  final Widget body;
  final List<Widget> actions;
  final Widget? sidebar;

  /// What the app bar shows under its title, such as a screen's tabs.
  final PreferredSizeWidget? bottom;

  @override
  State<SidebarScaffold> createState() => _SidebarScaffoldState();
}

class _SidebarScaffoldState extends State<SidebarScaffold> {
  var _sidebarShown = true;

  @override
  Widget build(BuildContext context) {
    final sidebar = widget.sidebar;
    final beside =
        MediaQuery.sizeOf(context).width >= Breakpoints.sidebarBeside;
    return Scaffold(
      appBar: AppBar(
        leading: sidebar == null ? null : _sidebarButtons(context, beside),
        leadingWidth: sidebar == null
            ? null
            : 2 * kMinInteractiveDimension + Spacing.small,
        title: Text(widget.title),
        actions: widget.actions,
        bottom: widget.bottom,
      ),
      drawer: sidebar != null && !beside ? Drawer(child: sidebar) : null,
      // Only the button opens the drawer: on iOS a drag from the left edge goes back.
      drawerEnableOpenDragGesture: false,
      body: sidebar != null && beside && _sidebarShown
          ? Row(
              children: [
                SizedBox(width: Widths.sidebar, child: sidebar),
                const VerticalDivider(),
                Expanded(child: widget.body),
              ],
            )
          : widget.body,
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
}
