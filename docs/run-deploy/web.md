# Web

## Commands
| Key | Command |
|---|---|
| `run-web` | `flutter run -d chrome -t lib/admin_main.dart` |
| `build-web` | `flutter build web -t lib/admin_main.dart --csp --no-web-resources-cdn --base-href /admin/ --no-wasm-dry-run` |
| `mirror-fonts` | `dart run tool/mirror_noto_fonts.dart` |
| `serve-page` | `ADMIN_WEB_DIR=../bookserver-front-end/build/web cargo run` |

## Run
1. Start the backend, as its [run steps](../../../bookserver-back-end/docs/run-deploy/local.md) say.
2. Run the admin web page in Chrome — [`run-web`](#commands). `web_dev_config.yaml` sends its calls to the backend at `localhost:8080`. Fonts for other scripts, such as Japanese, show only in a built page.

## Deploy
1. Build the page, in the frontend folder — [`build-web`](#commands). It lands in `build/web/`, which each build empties first.
2. Copy the fonts for other scripts and emoji into it, with the licences of the page's fonts — [`mirror-fonts`](#commands): about 36 MB, of which a browser loads only the pieces a page shows.
3. Start the server with the page, in the backend folder — [`serve-page`](#commands) — and open http://localhost:8080/admin/; through `tailscale serve` the page is that address's `/admin/` ([tailscale.md](../../../bookserver-back-end/docs/run-deploy/tailscale.md)).
