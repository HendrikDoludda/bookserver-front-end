import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Adds to [LicenseRegistry] the licences Flutter's `NOTICES` leave out, as they hold only the
/// packages': Material Icons', whose font `uses-material-design` bundles from the SDK; hls.js', a
/// file media_kit bundles; and on each platform but Linux, those of the libraries in the libmpv
/// build bundled there, with where their sources are.
void registerLicences() {
  final platform = defaultTargetPlatform;
  final shown = [
    for (final licence in bundledLicences)
      if (licence.on.contains(platform)) licence,
  ];
  LicenseRegistry.addLicense(() async* {
    for (final licence in shown) {
      for (final file in licence.files) {
        yield LicenseEntryWithLineBreaks([licence.name], await _load(file));
      }
    }
    final inLibmpv = [
      for (final licence in shown)
        if (licence.inLibmpv) licence.name,
    ];
    if (inLibmpv.isNotEmpty) {
      yield LicenseEntryWithLineBreaks(inLibmpv, await _load(libmpvSources));
    }
  });
}

Future<String> _load(String file) =>
    rootBundle.loadString('assets/licences/$file');

/// The file in `assets/licences/` that says where the sources of the libmpv builds are.
@visibleForTesting
const libmpvSources = 'libmpv_SOURCES.txt';

/// What a library is shown under, the files in `assets/licences/` that hold its licence, and the
/// platforms whose builds carry it.
@visibleForTesting
class BundledLicence {
  const BundledLicence(this.name, this.files)
    : on = TargetPlatform.values,
      inLibmpv = false;

  const BundledLicence.libmpv(this.name, this.files, this.on) : inLibmpv = true;

  final String name;
  final List<String> files;
  final List<TargetPlatform> on;

  /// Whether it is in the libmpv builds, whose sources [libmpvSources] names.
  final bool inLibmpv;
}

const _libmpv = [
  TargetPlatform.android,
  TargetPlatform.iOS,
  TargetPlatform.macOS,
  TargetPlatform.windows,
];
const _apple = [TargetPlatform.iOS, TargetPlatform.macOS];
const _appleAndWindows = [
  TargetPlatform.iOS,
  TargetPlatform.macOS,
  TargetPlatform.windows,
];
const _androidAndWindows = [TargetPlatform.android, TargetPlatform.windows];
const _windows = [TargetPlatform.windows];

/// Every licence [registerLicences] adds, with the platforms it adds it on. What each libmpv build
/// holds was read from the libraries themselves: Apple's are frameworks of their own, with what
/// libplacebo and MoltenVK are built from linked into those two; Android's and Windows' are linked
/// into libmpv, and ANGLE's lie beside it on Windows.
@visibleForTesting
const bundledLicences = [
  BundledLicence('Material Icons', ['MaterialIcons_LICENSE.txt']),
  BundledLicence('hls.js', ['hls.js_LICENSE.txt']),
  BundledLicence.libmpv('mpv', ['mpv_LICENSE.LGPL.txt'], _libmpv),
  BundledLicence.libmpv('FFmpeg', [
    'FFmpeg_COPYING.LGPLv3.txt',
    'FFmpeg_COPYING.GPLv3.txt',
  ], _libmpv),
  BundledLicence.libmpv('libass', ['libass_COPYING.txt'], _libmpv),
  BundledLicence.libmpv('FreeType', ['FreeType_FTL.txt'], _libmpv),
  BundledLicence.libmpv('FriBidi', ['FriBidi_COPYING.txt'], _libmpv),
  BundledLicence.libmpv('HarfBuzz', ['HarfBuzz_COPYING.txt'], _libmpv),
  BundledLicence.libmpv('dav1d', ['dav1d_COPYING.txt'], _libmpv),
  BundledLicence.libmpv('Mbed TLS', ['MbedTLS_LICENSE.txt'], _libmpv),
  BundledLicence.libmpv('libxml2', ['libxml2_Copyright.txt'], _libmpv),
  BundledLicence.libmpv('libpng', ['libpng_LICENSE.txt'], _appleAndWindows),
  BundledLicence.libmpv('uchardet', ['uchardet_COPYING.txt'], _appleAndWindows),
  BundledLicence.libmpv('libplacebo', ['libplacebo_LICENSE.txt'], _apple),
  BundledLicence.libmpv('fast_float', ['fast_float_LICENSE-MIT.txt'], _apple),
  BundledLicence.libmpv('MoltenVK', ['MoltenVK_LICENSE.txt'], _apple),
  BundledLicence.libmpv('cereal', ['cereal_LICENSE.txt'], _apple),
  BundledLicence.libmpv('zlib', ['zlib_LICENSE.txt'], _androidAndWindows),
  BundledLicence.libmpv('libjpeg-turbo', [
    'libjpeg-turbo_LICENSE.txt',
  ], _windows),
  BundledLicence.libmpv('zimg', ['zimg_COPYING.txt'], _windows),
  BundledLicence.libmpv('glslang', ['glslang_LICENSE.txt'], _appleAndWindows),
  BundledLicence.libmpv('shaderc', ['shaderc_LICENSE.txt'], _appleAndWindows),
  BundledLicence.libmpv('SPIRV-Tools', [
    'SPIRV-Tools_LICENSE.txt',
  ], _appleAndWindows),
  BundledLicence.libmpv('SPIRV-Cross', [
    'SPIRV-Cross_LICENSE.txt',
  ], _appleAndWindows),
  BundledLicence.libmpv('oneVPL', ['oneVPL_LICENSE.txt'], _windows),
  BundledLicence.libmpv('Little CMS', ['LittleCMS_LICENSE.txt'], _windows),
  BundledLicence.libmpv('MuJS', ['MuJS_COPYING.txt'], _windows),
  BundledLicence.libmpv('AMF', ['AMF_LICENSE.txt'], _windows),
  BundledLicence.libmpv('nv-codec-headers', [
    'nv-codec-headers_NOTICES.txt',
  ], _windows),
  BundledLicence.libmpv('ANGLE', ['ANGLE_LICENSE.txt'], _windows),
  BundledLicence.libmpv('SwiftShader', ['SwiftShader_LICENSE.txt'], _windows),
  BundledLicence.libmpv('Vulkan Loader', [
    'Vulkan-Loader_LICENSE.txt',
  ], _windows),
];
