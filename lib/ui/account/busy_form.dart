import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:material_ui/material_ui.dart';

/// The state a form shares while it sends one request at a time: whether one is on its way, and
/// the text of the last one's failure.
mixin BusyForm<T extends StatefulWidget> on State<T> {
  var busy = false;
  String? errorKey;

  /// Runs [action] with the form busy, and shows its failure.
  Future<void> run(Future<void> Function() action) async {
    setState(() {
      busy = true;
      errorKey = null;
    });
    try {
      await action();
    } on Exception catch (error) {
      if (mounted) {
        setState(
          () => errorKey = errorTextKey(error, CatalogScope.of(context)),
        );
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  /// The last failure's text, in the theme's error colour; null while there is none.
  Widget? errorText(BuildContext context) => switch (errorKey) {
    final key? => Text(
      context.t(key),
      style: TextStyle(color: Theme.of(context).colorScheme.error),
    ),
    null => null,
  };
}
