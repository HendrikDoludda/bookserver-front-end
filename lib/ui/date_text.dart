import 'package:material_ui/material_ui.dart';

/// [time]'s day in the language's short form, on the device's clock: "Dec 6, 2026" in English,
/// "6. Dez. 2026" in German.
String dateText(BuildContext context, DateTime time) =>
    MaterialLocalizations.of(context).formatShortDate(time.toLocal());

/// A calendar [day] that the server keeps at midnight UTC — a release date — as [dateText]
/// writes it, the same day on every device's clock.
String dayText(BuildContext context, DateTime day) =>
    MaterialLocalizations.of(context)
        .formatShortDate(DateTime(day.year, day.month, day.day));

/// [time]'s day as [dateText] writes it, then its time of day in the language's form — on a
/// 24-hour clock wherever the device is set to one.
String dateTimeText(BuildContext context, DateTime time) {
  final local = time.toLocal();
  final clock = MaterialLocalizations.of(context).formatTimeOfDay(
    TimeOfDay.fromDateTime(local),
    alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
  );
  // Material has no format for both; intl's own date-and-time formats join them with a space.
  return '${dateText(context, local)} $clock';
}
