import 'package:material_ui/material_ui.dart';

/// Shows a menu of [items] over the card [cardContext] built, and answers the value chosen; null
/// when the menu closes without a choice.
Future<T?> showCardMenu<T>(
  BuildContext cardContext,
  List<PopupMenuEntry<T>> items,
) {
  final card = cardContext.findRenderObject()! as RenderBox;
  final overlay =
      Overlay.of(cardContext).context.findRenderObject()! as RenderBox;
  return showMenu<T>(
    context: cardContext,
    position: RelativeRect.fromRect(
      card.localToGlobal(Offset.zero, ancestor: overlay) & card.size,
      Offset.zero & overlay.size,
    ),
    items: items,
  );
}
