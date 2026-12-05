import 'package:bookserver/i18n/catalog.dart';
import 'package:material_ui/material_ui.dart';

// Units of 1000, as macOS, iOS and Android write a file's size.
const _units = [
  ('browse.size_kb', 1e3),
  ('browse.size_mb', 1e6),
  ('browse.size_gb', 1e9),
  ('browse.size_tb', 1e12),
];

/// [bytes] as a size, such as a file's or the room left on a drive: in kilo-, mega-, giga- or
/// terabytes, with one decimal below 10 — in the next unit up once its number would round to 1000.
String sizeText(BuildContext context, int bytes) {
  var (key, unit) = _units.first;
  for (final larger in _units.skip(1)) {
    if (_rounded(bytes / unit) < 1000) {
      break;
    }
    (key, unit) = larger;
  }
  return context.t(key, {'size': context.number(_rounded(bytes / unit))});
}

/// [value] with one decimal below 10, whole from there.
num _rounded(double value) =>
    value < 10 ? (value * 10).round() / 10 : value.round();
