import 'package:material_ui/material_ui.dart';

/// A language's emoji in the space of an icon, so the names line up with or without one.
class LanguageIcon extends StatelessWidget {
  const LanguageIcon(this.icon, {super.key});

  final String? icon;

  @override
  Widget build(BuildContext context) {
    final size = IconTheme.of(context).size;
    return SizedBox(
      width: size,
      child: Text(
        icon ?? '',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: size),
      ),
    );
  }
}
