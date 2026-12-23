import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/error_text.dart';
import 'package:bookserver/ui/notice.dart';
import 'package:material_ui/material_ui.dart';

/// [child] once there is one, under a progress bar while [loading]; or why it didn't load, [error],
/// with Reload under it.
class LoadedBody extends StatelessWidget {
  const LoadedBody({
    super.key,
    required this.loading,
    required this.error,
    required this.onReload,
    required this.child,
  });

  final bool loading;
  final Exception? error;
  final VoidCallback onReload;
  final Widget? child;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      switch (error) {
        final error? => Notice(
          text: context.t(errorTextKey(error, CatalogScope.of(context))),
          color: Theme.of(context).colorScheme.error,
          action: FilledButton.tonal(
            onPressed: loading ? null : onReload,
            child: Text(context.t('browse.reload')),
          ),
        ),
        null => child ?? const SizedBox.shrink(),
      },
      if (loading)
        const Align(
          alignment: Alignment.topCenter,
          child: LinearProgressIndicator(),
        ),
    ],
  );
}

/// How many photos a list holds, or how many of them the device is shown where that is fewer.
String photoCountText(BuildContext context, int photoCount, int listedCount) =>
    listedCount == photoCount
    ? context.plural('photos.photo_count', photoCount)
    : context.plural('photos.shown_of', photoCount, {'listed': listedCount});
