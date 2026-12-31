# Changed packages

Each folder's licence is its `LICENSE`; all are MIT.

| Folder | Copied from | Used through |
|---|---|---|
| `fleather`, `parchment` | [fleather](https://pub.dev/packages/fleather) 1.28.0, [parchment](https://pub.dev/packages/parchment) 1.27.0: `lib/`, `LICENSE`, `pubspec.yaml` | `dependency_overrides` |
| `media_kit_hdr`, `media_kit_hdr_libs_ios`, `media_kit_hdr_libs_macos` | `packages/` of [media_kit_hdr](https://github.com/getmydia/media_kit_hdr) 0.1.0, commit `a8cf27a` | `dependencies` |
| `media_kit_video` | `forks/` of the same commit: 2.0.1 with the changes in its `PATCHES.md` | `dependency_overrides` |

To update: copy the new version over, run its own tests, then make these changes again.

## parchment

- `lib/src/document/attributes.dart`: the attributes `font`, `fontSize` and `paragraphStyle`, with their builders and
  entries in the registry.
- `pubspec.yaml`: without `dev_dependencies`; `publish_to: none`.

## fleather

- `lib/src/widgets/looks.dart`: new, `FleatherLooks`, through which the app draws lines and pieces itself; exported in
  `lib/fleather.dart`.
- `lib/src/widgets/text_line.dart`: asks `FleatherLooks` for styles and alignment, and lets a line grow with its
  largest piece then.
- `lib/src/widgets/controller.dart`: `font` and `fontSize` can be chosen before typing.
- `pubspec.yaml`: without what only its own repository uses; `publish_to: none`.

## media_kit_hdr

- `getProperty`, which reads a value of libmpv's on the plugin's own queue: `MpvSurfacePlugin.swift`,
  `lib/src/surface_platform.dart`, `lib/src/controller.dart`, with its tests.
- The picture stays black until it is drawn in the source's colours: `PictureCover.swift` (new), `showPicture` in the
  same three files, with its Dart tests, and `cover` in both `MpvHostView` files.
- The layer's HDR state is looked after ten times a second instead of once (`MpvSurfacePlugin.swift`), without the
  brightness metadata MoltenVK adds; on iOS it is switched on in the first place (`MpvHostView+macOS.swift`,
  `MpvHostView+iOS.swift`).
- Without `linux/` and `windows/`: the Linux part needs newer system packages than the image the app is built in has.
- `pubspec.yaml`: macOS and iOS only; `wakelock_plus` from 1.8.0, as another package holds it back; without
  `resolution: workspace`; `publish_to: none`.

## media_kit_hdr_libs_ios, media_kit_hdr_libs_macos

- `Makefile`: downloads our own build of libmpv, a zip with the archive in it, from
  [our fork](https://github.com/HendrikDoludda/libmpv-darwin-build/releases), whose README lists what differs.
- `pubspec.yaml`: without `resolution: workspace`; `publish_to: none`.

## media_kit_video

Unchanged.
