import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';

/// This device's own name, for the list of devices its user is signed in on: the computer's
/// name, the name a phone was given in its settings, the browser for the web page. Null where
/// none can be read, so the caller keeps the system's name.
Future<String?> readDeviceName([DeviceInfoPlugin? plugin]) async {
  try {
    if (!kIsWeb && Platform.isLinux) {
      // device_info_plus names only the distribution there; the host name is the machine's own.
      return _shown(Platform.localHostname);
    }
    return _shown(
      deviceNameOf(await (plugin ?? DeviceInfoPlugin()).deviceInfo),
    );
  } on Exception {
    return null;
  }
}

/// The name [info] gives its device, or null where it gives none worth showing.
String? deviceNameOf(BaseDeviceInfo info) => switch (info) {
  MacOsDeviceInfo(:final computerName) => computerName,
  WindowsDeviceInfo(:final computerName) => computerName,
  // Without a special entitlement iOS answers only "iPhone" or "iPad", which still beats "iOS".
  IosDeviceInfo(:final name) => name,
  // The name from the phone's settings, which Android has only from 7.1 on.
  AndroidDeviceInfo(:final name, :final manufacturer, :final model) =>
    name.trim().isNotEmpty ? name : '$manufacturer $model',
  WebBrowserInfo(:final browserName) => switch (browserName) {
    BrowserName.chrome => 'Chrome',
    BrowserName.edge => 'Edge',
    BrowserName.firefox => 'Firefox',
    BrowserName.msie => 'Internet Explorer',
    BrowserName.opera => 'Opera',
    BrowserName.safari => 'Safari',
    BrowserName.samsungInternet => 'Samsung Internet',
    BrowserName.unknown => null,
  },
  _ => null,
};

String? _shown(String? name) => switch (name?.trim()) {
  final trimmed? when trimmed.isNotEmpty => trimmed,
  _ => null,
};
