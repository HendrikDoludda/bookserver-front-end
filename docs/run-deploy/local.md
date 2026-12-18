# Local

## Commands
| Key | Command |
|---|---|
| `flutter-sdk` | `git clone https://github.com/flutter/flutter.git -b stable ~/develop/flutter` |
| `flutter-path` | `echo 'export PATH="$HOME/develop/flutter/bin:$PATH"' >> ~/.zshrc` |
| `xcode` | `sudo sh -c 'xcode-select -s /Applications/Xcode.app/Contents/Developer && xcodebuild -runFirstLaunch'` |
| `cocoapods` | `brew install cocoapods` |
| `android-licenses` | `flutter doctor --android-licenses` |
| `doctor` | `flutter doctor` |
| `run-macos` | `flutter run -d macos` |
| `simulator` | `open -a Simulator` |
| `emulators` | `flutter emulators` |
| `emulator` | `flutter emulators --launch PASTE_EMULATOR_ID` |
| `devices` | `flutter devices` |
| `run-device` | `flutter run -d PASTE_DEVICE_ID` |

## Run
1. Install the Flutter SDK, which brings Dart — [`flutter-sdk`](#commands), then [`flutter-path`](#commands) and open a new terminal.
2. For iOS and macOS: install Xcode from the App Store, then [`xcode`](#commands) and [`cocoapods`](#commands).
3. For Android: install Android Studio and open it once, so it installs the Android SDK; accept the licenses — [`android-licenses`](#commands) — and create an emulator under *Device Manager*.
4. Check that each platform you build for shows ✓ — [`doctor`](#commands).
5. Start the backend, as its [run steps](../../../bookserver-back-end/docs/run-deploy/local.md) say.
6. Run the app on this Mac — [`run-macos`](#commands). While it runs, `r` reloads changed code and keeps the app's state, `R` restarts the app, `q` quits.
7. Or in the iOS simulator — [`simulator`](#commands) — or an Android emulator — [`emulators`](#commands), then [`emulator`](#commands) with an id from that list — and then [`run-device`](#commands) with an id from [`devices`](#commands).
8. Connect to the backend: `http://localhost:8080` on this Mac and in the iOS simulator, `http://10.0.2.2:8080` in the Android emulator, where `localhost` is the emulator itself. A release build takes `http://` only to `localhost`, `127.0.0.1` or `::1`, so not the emulator's `10.0.2.2`; any other server needs its `https://` address ([tailscale.md](../../../bookserver-back-end/docs/run-deploy/tailscale.md)).
9. A real iPhone or iPad gets the app from a Mac where Xcode has your personal Apple ID, as [ios.md](ios.md) says.
