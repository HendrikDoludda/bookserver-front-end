import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/data/video_api.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/media/media_place.dart';
import 'package:material_ui/material_ui.dart';

/// The entry of a movie's or a show's menu that puts it on the user's plan to watch, or takes it
/// off; none for anything a plan doesn't hold. [onChanged] runs once the server has the change.
/// [context] is the page's, which outlives the menu.
List<PopupMenuEntry<VoidCallback>> planChoices(
  BuildContext context,
  MediaPlace place,
  MediaItem item, {
  required VoidCallback onChanged,
}) => [
  if (item.planned case final planned?)
    PopupMenuItem(
      value: () async {
        if (await _setPlanned(context, place, item, planned: !planned)) {
          onChanged();
        }
      },
      child: Text(context.t(_textKey(planned))),
    ),
];

/// The bookmark in the top bar of a movie's or a show's page: filled while [item] is on the
/// user's plan to watch, a tap puts it on or takes it off. Nothing for an item without a plan, such
/// as an episode or another server's. [onChanged] runs once the server has the change.
class PlanButton extends StatefulWidget {
  const PlanButton({
    super.key,
    required this.place,
    required this.item,
    required this.onChanged,
  });

  final MediaPlace place;
  final MediaItem item;
  final VoidCallback onChanged;

  @override
  State<PlanButton> createState() => _PlanButtonState();
}

class _PlanButtonState extends State<PlanButton> {
  late bool? _planned = widget.item.planned;

  /// Whether a change is on its way to the server.
  var _saving = false;

  @override
  void didUpdateWidget(PlanButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.item, oldWidget.item)) {
      _planned = widget.item.planned;
    }
  }

  Future<void> _change(bool planned) async {
    setState(() => _saving = true);
    final saved = await _setPlanned(
      context,
      widget.place,
      widget.item,
      planned: planned,
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _saving = false;
      if (saved) {
        _planned = planned;
      }
    });
    if (saved) {
      widget.onChanged();
    }
  }

  @override
  Widget build(BuildContext context) => switch (_planned) {
    null => const SizedBox.shrink(),
    final planned => IconButton(
      isSelected: planned,
      icon: const Icon(Icons.bookmark_border),
      selectedIcon: const Icon(Icons.bookmark),
      tooltip: context.t(_textKey(planned)),
      onPressed: _saving ? null : () => _change(!planned),
    ),
  };
}

String _textKey(bool planned) =>
    planned ? 'media.plan_remove' : 'media.plan_add';

/// Whether the server has the change; one it refuses says so.
Future<bool> _setPlanned(
  BuildContext context,
  MediaPlace place,
  MediaItem item, {
  required bool planned,
}) async {
  // Taken before the wait: the page may be gone by the time the change fails.
  final messenger = ScaffoldMessenger.of(context);
  final notSaved = context.t('media.plan_not_saved');
  try {
    await place.session.authorized(
      (api, token) =>
          VideoApi(api).setPlanned(token, item.id, planned: planned),
    );
    return true;
  } on Exception {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(notSaved)));
    return false;
  }
}
