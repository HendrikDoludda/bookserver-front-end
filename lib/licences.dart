import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Adds to [LicenseRegistry] the licences Flutter's `NOTICES` leave out, as they hold only the
/// packages': Material Icons', CC BY 4.0, whose font `uses-material-design` bundles from the SDK.
void registerLicences() => LicenseRegistry.addLicense(_materialIcons);

Stream<LicenseEntry> _materialIcons() async* {
  final text = await rootBundle.loadString(
    'assets/licences/MaterialIcons_LICENSE.txt',
  );
  yield LicenseEntryWithLineBreaks(const ['Material Icons'], text);
}
