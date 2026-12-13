# Commands

| Command | What it does | Destructive |
|---|---|---|
| `flutter pub get` | Fetch the packages `pubspec.yaml` names, at the versions in `pubspec.lock` | no |
| `flutter pub add <package>` | Add a dependency from [pub.dev](https://pub.dev) | no |
| `flutter test` | Run the automated tests | no |
| `flutter analyze` | Static analysis with the lint rules in `analysis_options.yaml` | no |
| `dart format lib test tool` | Format the code: the folders CI checks | no |
| `python3 -c "import json, urllib.request; texts = json.load(urllib.request.urlopen('http://localhost:8080/api/v1/locales/en/translations')); open('assets/translations/en.json', 'w', encoding='utf-8').write(json.dumps(texts, indent=2, sort_keys=True, ensure_ascii=False) + '\n')"` | Refresh the built-in English from the local server, once the backend's English texts changed and the server restarted; a failed fetch leaves the file as it was | no |
| `flutter upgrade` | Update the Flutter SDK — deliberately, since every build then uses the new version | no |
| `docker run -d --name jf108 -p 127.0.0.1:18096:8096 -v <dir>/jf-config:/config -v <dir>/jf-cache:/cache -v <dir>/media:/media:ro jellyfin/jellyfin` | A test Jellyfin at `http://127.0.0.1:18096`, reachable from this computer only, for recording fixtures and live checks; `<dir>` holds its folders and `media/` | no |
| `docker run -d --name emby108 -p 127.0.0.1:18097:8096 -v <dir>/emby-config:/config -v <dir>/media:/media:ro emby/embyserver` | A test Emby at `http://127.0.0.1:18097`, the same way | no |
| `docker run -d --name plex108 -p 127.0.0.1:18098:32400 -v <dir>/plex-config:/config -v <dir>/plex-transcode:/transcode -v <dir>/media:/media:ro plexinc/pms-docker` | A test Plex at `http://127.0.0.1:18098`, left unclaimed: it answers this computer without a sign-in and holds no plex.tv token. The app reaches Plex only through plex.tv, so it is for recording fixtures | no |
| `docker exec -w /cache/gen jf108 /usr/lib/jellyfin-ffmpeg/ffmpeg -y -f lavfi -i testsrc2=size=1280x720:rate=24 -f lavfi -i sine=frequency=440:sample_rate=48000 -f lavfi -i sine=frequency=660:sample_rate=48000 -i en.srt -i en_forced.srt -i de.srt -i movie_chapters.txt -map 0:v -map 1:a -map 2:a -map 3 -map 4 -map 5 -map_chapters 6 -c:v libx264 -preset veryfast -b:v 500k -pix_fmt yuv420p -c:a:0 aac -b:a:0 96k -ac:a:0 2 -c:a:1 ac3 -b:a:1 192k -ac:a:1 6 -c:s srt -metadata:s:a:0 language=eng -metadata:s:a:1 language=deu -metadata:s:s:0 language=eng -metadata:s:s:1 language=eng -metadata:s:s:2 language=deu -disposition:a:0 default -disposition:a:1 0 -disposition:s:0 0 -disposition:s:1 forced -disposition:s:2 0 -t 300 movie.mkv` | Make a 5-minute test movie in `<dir>/jf-cache/gen` with Jellyfin's own ffmpeg: English stereo and German 5.1, three subtitles (the second forced), and chapters from `movie_chapters.txt` (`;FFMETADATA1`). The three `.srt` files and the chapter file go there first | no |
| `docker rm -f jf108 emby108 plex108` | Stop and remove the three test servers; their settings and watch state stay in `<dir>` | yes |
