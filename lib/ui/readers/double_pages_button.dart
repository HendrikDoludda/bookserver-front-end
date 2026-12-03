import 'dart:async';

import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/preferences_scope.dart';
import 'package:material_ui/material_ui.dart';

/// Whether two pages fit side by side: in a window wider than tall.
bool pairsFit(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  return size.width > size.height;
}

/// The reader bar's switch between one page at a time and two side by side, kept in the device's
/// preferences. A reader shows it while its pages turn, in a window where [pairsFit].
class DoublePagesButton extends StatelessWidget {
  const DoublePagesButton({super.key});

  @override
  Widget build(BuildContext context) {
    final preferences = PreferencesScope.of(context);
    final on = preferences.preferences.doublePages;
    return IconButton(
      isSelected: on,
      icon: const Icon(Icons.auto_stories_outlined),
      selectedIcon: const Icon(Icons.auto_stories),
      tooltip: context.t(on ? 'reader.single_page' : 'reader.double_pages'),
      onPressed: () => unawaited(preferences.setDoublePages(!on)),
    );
  }
}
