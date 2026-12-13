import 'package:bookserver/ui/platform.dart';
import 'package:bookserver/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Opens a panel of the player's over the video: at its side on a desktop and on a phone or a
/// tablet held sideways, below it on one held upright, so the picture stays in sight.
Future<void> showPlayerPanel(BuildContext context, WidgetBuilder builder) {
  final size = MediaQuery.sizeOf(context);
  if (isPhoneOrTablet() && size.width <= size.height) {
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: builder,
    );
  }
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    transitionDuration: const Duration(milliseconds: 200),
    // A dialog's route sits under the app's theme, not the player's dark one.
    pageBuilder: (context, _, _) => Theme(
      data: darkTheme,
      child: Builder(
        builder: (context) => Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Material(
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            child: SizedBox(
              width: Widths.sidePanel,
              height: double.infinity,
              child: SafeArea(child: Builder(builder: builder)),
            ),
          ),
        ),
      ),
    ),
    transitionBuilder: (context, animation, _, child) => SlideTransition(
      position: Tween(
        begin: Offset(
          Directionality.of(context) == TextDirection.ltr ? 1 : -1,
          0,
        ),
        end: Offset.zero,
      ).chain(CurveTween(curve: Curves.easeOutCubic)).animate(animation),
      child: child,
    ),
  );
}

/// A heading inside one of the player's panels.
class PanelHeading extends StatelessWidget {
  const PanelHeading(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(
      Spacing.medium,
      Spacing.medium,
      Spacing.medium,
      Spacing.small,
    ),
    child: Semantics(
      header: true,
      child: Text(text, style: Theme.of(context).textTheme.titleSmall),
    ),
  );
}
