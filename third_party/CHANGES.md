# Changed packages

Copies of [fleather](https://pub.dev/packages/fleather) 1.28.0 and
[parchment](https://pub.dev/packages/parchment) 1.27.0, both MIT (each folder's `LICENSE`), used through
`dependency_overrides`. Only `lib/`, `LICENSE` and `pubspec.yaml` are copied.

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
