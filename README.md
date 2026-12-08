# TVsrael

All the free, publicly available Israeli TV channels in one app, for Android phones and Android TV.

## Channels

| Channel | |
| --- | --- |
| Kan 11 · Keshet 12 · Reshet 13 · Now 14 | General |
| i24NEWS · Knesset Channel | News |
| Channel 9 · Makan 33 | General |
| Kan Educational | Kids |

The list comes from [`assets/channels.json`](assets/channels.json) on `main`, so most fixes don't need a new release (see [Fixing a channel](#fixing-a-channel)).

## Features

- **One app for phone and TV.** It detects Android TV and switches to a remote-friendly layout.
- **Remote control support.** Navigate with the D-pad, press OK to play, and use **Up/Down** or **CH+/CH−** to change channel while watching. The **Menu** key adds a channel to favorites.
- **Favorites and "continue watching".** Long-press a channel to add it to favorites. The last channel you watched is one tap (or one OK press) away.
- **Automatic failover.** Each channel can have several stream sources. If one fails or stalls, the player moves to the next one.
- **Finds moved streams by itself.** For some channels the app reads the broadcaster's live page to get the current stream address. For sites that hide it, it can open the page in a hidden browser and catch the address the site's own player uses (Android). The last address that worked is remembered so the next tune-in is fast.
- **Self-updating channel list.** The list is downloaded from GitHub on launch, when the app comes back to the foreground after 30 minutes, and from **Settings → Update channel list**. If a channel fails completely, the app also checks GitHub for a fix before showing an error. It works offline using the cached or bundled copy.
- **One-tap problem reports.** When a channel won't play, the error screen has a **Report a problem** button, and the app can report broken channels automatically (it asks once). Reports become GitHub issues, one per broken channel, with no form to fill in. See [report-relay/](report-relay/README.md).
- **Android Auto.** Channels play on the car screen, with video **only while the car is parked**. When the car moves, the channel continues as audio only. See [Android Auto](#android-auto).
- **Picture-in-picture on phones**, plus swipe up/down to change channel.
- **Hebrew-first interface** (right-to-left), with English available in Settings.

## Install

1. Download the latest `TVsrael-*.apk` from [Releases](https://github.com/mikealexx/TVsrael/releases/latest).
2. Open it on your device and allow installing from unknown sources if asked.
   - **Android TV:** use an app like *Downloader* or *Send Files to TV* to get the APK onto the TV.
3. **Upgrading from v2.x:** uninstall the old app first. v3 is a full rewrite, signed with a different key.

Requires Android 7.0 (API 24) or newer.

## Android Auto

TVsrael shows up in Android Auto with the channel list, previous / play-pause / next buttons, and the live channel on the car display. The steering-wheel (and car media) **next / previous** buttons change channel, and **play/pause** pauses; the car shows the channel name as the track title.

- **Video only while parked.** The app reads the car's speed and draws video only when it is ~0. Once the car moves, video is hidden and only the audio plays (no video data is downloaded). If the car doesn't share its speed, it stays audio-only. The first time, Android Auto asks on the phone for permission to read the car's speed.
- **It appears as a navigation app.** That's the only way Android Auto lets an app draw on the car display. So only one of TVsrael or your navigation app (Waze, Maps) can be open on the car screen at a time.
- **Installing:** Android Auto only runs apps it believes came from Google Play. Install the APK with an installer that marks it that way, such as AAAD. Turning on Android Auto's developer option *Unknown sources* is not enough for this kind of app. If TVsrael doesn't appear, enable it in Android Auto → *Customize launcher*.
- Some cars only allow a limited number of rows in lists while driving, so the channel list may be shortened until you stop.

## Fixing a channel

Stream URLs change. When a channel breaks:

1. Run the health check from the repo root (from an Israeli connection if possible):

   ```sh
   dart run tool/health_check.dart
   ```

   A scheduled GitHub Action also runs it every day and opens an issue when a channel is down. Reports from users arrive as issues labelled `channel-report`.
2. Find the current stream URL. Open the broadcaster's live page in a desktop browser, open DevTools → Network, filter by `m3u8`, and start the player.
3. Edit the channel's `sources` in [`assets/channels.json`](assets/channels.json) and push to `main`. Installed apps pick up the change on their next launch.

### `channels.json` format

```jsonc
{
  "schema": 2,
  "minAppVersion": "3.0.0",        // apps older than this show an "update available" banner
  "reportUrl": "https://tvsrael-report.<account>.workers.dev/report", // optional: problem-report relay
  "channels": [
    {
      "id": "kan11",                // stable id (used for favorites); never change it
      "number": 11,                 // shown in the player overlay
      "name": { "he": "כאן 11", "en": "Kan 11" },
      "logo": "logos/kan11.png",    // path under assets/ (bundled + served from GitHub) or a full URL
      "category": "general",
      "sources": [                  // tried in order until one plays
        {
          "url": "https://.../playlist.m3u8",
          "headers": { "Referer": "https://www.kan.org.il/" }
        },
        {
          // Find the current URL on a web page at play time (regex; group 1 or the whole match).
          // "url" is used as a fallback if the page changes.
          "scrape": { "page": "https://...", "pattern": "data-hls-url=\"([^\"]+)\"" },
          "url": "https://.../fallback.m3u8",
          // Optional token provider applied to the final URL.
          "auth": "mako"
        },
        {
          // Android only: load the page in a hidden WebView and capture the first request
          // whose URL matches "match" (make it specific enough to skip ad streams).
          // Use it for sites that build the URL in JavaScript or block plain downloads.
          "sniff": { "page": "https://13tv.co.il/live/", "match": "cloudfront\\.net/out/v1/[0-9a-f]+/index\\.m3u8", "timeoutSeconds": 20 },
          "url": "https://.../fallback.m3u8"
        }
      ]
    }
  ]
}
```

For each source the app tries, in order: the cached URL that last worked (discovered sources only), `scrape`, `sniff`, then `url`. Then it applies `auth`.

Available `auth` providers: `mako` (Keshet 12's Akamai token, the same one mako.co.il's own player requests).

To find a `sniff` pattern, load the page with Chrome's network log and look for the playlist request:

```sh
google-chrome --headless=new --autoplay-policy=no-user-gesture-required \
  --log-net-log=net.json --virtual-time-budget=20000 --dump-dom https://13tv.co.il/live/ > /dev/null
grep -oE 'https?://[^"\\ ]+\.m3u8' net.json | sort -u
```

> The root `channels.json` is the old v2 format. Installed v2 apps still download it, so it's kept as is. v3 reads only `assets/channels.json`.

## Development

Built with Flutter (see `pubspec.yaml` for the SDK version).

```sh
flutter pub get
flutter run -d linux                               # desktop, phone layout
flutter run -d linux --dart-define=TVSRAEL_TV=true # desktop, TV layout (arrows, Enter, Menu key)
flutter run                                        # Android device/emulator
flutter run --dart-define=TVSRAEL_DISCOVERY_ONLY=true  # use only scrape/sniff sources (tests them)
flutter run --dart-define=TVSRAEL_REPORT_URL=https://...  # report relay before it's in channels.json
flutter test                                       # unit + widget tests
flutter build apk --release
```

Running on the Linux desktop is the quickest way to develop. It uses libmpv for playback (through `video_player_media_kit`), so install it first: `sudo apt install libmpv-dev`. Android builds still use ExoPlayer.

Project layout:

```text
lib/
  core/       constants, theme, HTTP client, TV detection
  data/       channel config models, repository (remote → cache → bundled), stream resolver
  state/      Riverpod providers (channels, favorites, last channel, language)
  features/
    home/     channel grid, settings
    player/   player screen + PlaybackController (failover, stall detection, zapping)
  l10n/       Hebrew/English strings
tool/health_check.dart   stream checker used by CI
lib/car/                 Dart side of Android Auto (channel list + stream resolution for the car)
android/app/src/main/kotlin/.../car/  Android Auto screen, parked-only video player
report-relay/            Cloudflare Worker that turns in-app reports into GitHub issues
```

**Releases:** push a tag like `v3.0.0` and CI builds and publishes the APK. For a stable signing key across releases, add the `KEYSTORE_BASE64`, `KEYSTORE_PASSWORD`, `KEY_ALIAS` and `KEY_PASSWORD` repository secrets (see `.github/workflows/ci.yml`). Without them, release APKs are debug-signed.

The previous native Android (Java) version is preserved under the `v2-legacy` tag and the `play_store_*` / `non_play_store_*` branches.

## Privacy Policy

TVsrael doesn't collect any personal information. Broken-channel reports are anonymous and optional. See the [Privacy Policy](PRIVACY.md).

## Contact

Questions, feedback or a broken channel? [Open an issue](https://github.com/mikealexx/TVsrael/issues) or email [mikealexx97@gmail.com](mailto:mikealexx97@gmail.com).

## License

MIT. See [LICENSE](LICENSE). Channel names and logos belong to their respective owners.
