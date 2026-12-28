# Absorb Vita

Absorb Vita is an unofficial, open-source Audiobookshelf client for the
PlayStation Vita, based on the [Absorb app](https://github.com/pounat/absorb)
(its UX and feature set) and built with
[`flutter-vita`](https://github.com/flutter-vita/flutter-vita). It is an
independent native Flutter/Vita implementation — no Absorb source code or
assets are included. It signs in to your Audiobookshelf server, browses
libraries and covers, **downloads audiobooks to `ux0:` with real streaming +
resume**, plays them offline, syncs listening progress back to the server, and
reads CBZ/ZIP manga and EPUB books (pages streamed on demand, or saved offline).

[![Latest release](https://img.shields.io/github/v/release/psychomantium/absorb-vita?label=release)](https://github.com/psychomantium/absorb-vita/releases/latest)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Project page](https://img.shields.io/badge/project-page-6EE7B7.svg)](https://psychomantium.github.io/absorb-vita/)

**Download:** [Latest VPK release](https://github.com/psychomantium/absorb-vita/releases/latest) · **Project page:** [psychomantium.github.io/absorb-vita](https://psychomantium.github.io/absorb-vita/) · **Source:** [psychomantium/absorb-vita](https://github.com/psychomantium/absorb-vita) · **Changelog:** [CHANGELOG.md](CHANGELOG.md) · **Credits:** [NOTICE.md](NOTICE.md)

> **Based on:** the [Absorb app](https://github.com/pounat/absorb) for
> Audiobookshelf (UX/features). Absorb Vita is an independent native PS Vita
> implementation; no Absorb source code, artwork, or assets are included. It
> is unofficial and not affiliated with or endorsed by the Absorb project,
> Audiobookshelf, or Sony Interactive Entertainment. “PlayStation” and “PS
> Vita” are trademarks of Sony Interactive Entertainment.
>
> **Project notes:** Written mostly by **DeepSeek**, with direction, review and
> testing by the project author. Tested on a **PS Vita PCH-2000 Slim**.
>
> **Personal use notice:** This is a personal hobby project, made for personal
> use only, to enjoy my own audiobook library on my PS Vita through my own
> Audiobookshelf server. It is not intended for distributing or sharing
> copyrighted books or other media, and it does not include any books, server
> content, or DRM circumvention. Use it only with content you own or are
> authorized to access. The source code itself remains available under the MIT
> License.

The latest release VPK is attached to
[GitHub Releases](https://github.com/psychomantium/absorb-vita/releases/latest).
A local build lands at `build/vita/absorb_vita.vpk`:

- Title ID: `ABSOR0001`
- Name: `Absorb Vita`
- Size: ~15 MB

Start-up renders its first frame before any plugin, file or network call, and
every boot step is written to `ux0:data/ABSOR0001/boot.log` as well as shown on
a boot screen, so a console that cannot get past the splash still says why.

## Install on the Vita

1. Make sure the console is hacked (HENkaku / Enso) and **VitaShell** is installed.
2. Install `libshacccg.suprx`:
   - Install the PlayStation Mobile Runtime + its 2.01 update.
   - Install [ShaRKF00D](https://github.com/Rinnegatamante/ShaRKF00D) with VitaShell and launch it (it opens no UI and exits when done).
   - Confirm `ur0:data/libshacccg.suprx` exists in VitaShell.
   *Without this file the app launches but renders a blank screen.*
3. Copy `absorb_vita.vpk` to the memory card (VitaShell FTP or USB) and press **✕** on it to install.
4. Launch **Absorb Vita** from LiveArea.
5. On the sign-in screen enter your Audiobookshelf URL (the field starts prefilled with `http://`; just append the host/port, or type/paste a full `https://…` URL). Username and password, or enable **API token** mode and paste a token from Audiobookshelf's *Settings → Users → API Tokens*. Reverse-proxy subpaths such as `https://example.com/audiobookshelf` are supported and sent on every request.

Optional, only if you want to deploy builds over Wi-Fi with `flutter-vita run`: install `flutter-vita-bridge-<version>.vpk` from the [flutter-vita releases](https://github.com/flutter-vita/flutter-vita/releases/latest), start **Flutter Bridge**, then run `flutter-vita install ~/absorb-vita`.

## Using the app

- **D-pad / left stick** moves focus, **✕** activates, **○** goes back. Front touch works; rear touch is disabled to avoid accidental swipes while listening/reading.
- **Screen lock**: in the Player and ebook/manga reader, tap the **lock icon** in the top bar. Touch, D-pad, face buttons and back are blocked while locked (auto-dim still works); **hold SELECT for ~1 second** to unlock.
- **Library**: browse up to 50 items per library, switch library tabs, search by title/author/series, refresh.
- **Book details**: cover, author, duration, server listening progress, **Download / Resume / Pause / Delete / Play**.
- **Manga & ebook reader**: CBZ/ZIP image archives and EPUB books open immediately with **Read** — only the ZIP central directory and the pages/chapters you view are fetched from the server over HTTP Range, so a 400 MB manga volume starts without downloading the whole file. **Save offline** downloads the complete file (resumable) to `ux0:data/ABSOR0001/ebooks/` for offline reading. Pages are decoded at screen resolution (~800/560 px height), images are read one page at a time so large manga files do not fill RAM, and the next page is prefetched. Swipe (or use D-pad / L / R) to turn pages. **Horizontal** view rotates pages 90° into landscape so they fill the screen and swipes sideways; **Vertical** keeps pages upright and swipes up/down. **LTR / RTL** selects left-to-right or right-to-left order for manga. CBZ pages are sorted naturally (`page2` before `page10`); EPUB text is extracted into readable pages with chapters in spine order. Supported: CBZ, ZIP, EPUB; PDF/CBR are not supported yet.
- **Downloads**: shows every file's progress, size, speed state, error, and pause-all/resume-all. Interrupted downloads resume from the `.part` file with an HTTP `Range` request; no need to start over.
- **Library / cross-app progress**: listening progress is fetched from `GET /api/me/progress` and merged onto books (Audiobookshelf list endpoints omit it), so library progress bars, the **In Progress** filter, **Progress** sort, and the **Continue listening** shelf reflect listening done in Absorb or any other Audiobookshelf app. Refreshes on launch, manual refresh, app resume, returning from a book, every 2 minutes while online, and immediately as local playback syncs.
- **Player**: play/pause, ±30 s skip, chapter list, sync-now. Progress is written to `PATCH /api/me/progress/:id` every 20 s, on pause/seek/stop, and on completion. If the server is unreachable the position is queued locally and flushed on the next successful connection.
- **Settings**: server status, storage used, download folder (change / move existing downloads), pending progress sync, custom CA toggle, auto-dim, automatic update checks, sign out.
- **Updates**: on launch (max once per 24 h) the app checks GitHub Releases and shows a tappable **Update available** banner when a newer version exists. Tap it (or open **Settings → Updates → Check now**) to read release notes and **Download VPK** to `ux0:data/ABSOR0001/updates/`; install it from VitaShell — login/downloads/settings are kept. Automatic checks can be disabled in Settings, and **Skip this version** hides a release's banner.

Data is stored under `ux0:data/ABSOR0001/`:
- `downloads/manifest.json` — index of downloaded books/tracks (the audio files
  themselves default to `ux0:music/Audiobooks/<book>/`; change the destination
  and move existing files in **Settings → Download folder**)
- `downloads/` — legacy default audio folder (used if selected or as fallback)
- `ebooks/` — offline ebook/comic files (CBZ/ZIP/EPUB) and resumed `.part` downloads
- `updates/` — downloaded update VPKs (`absorb_vita-vX.Y.vpk`)
- `cache/covers/` — cover thumbnails (auto-pruned to 120 files)
- `cache/libraries.json` — offline library listing
- `support/shared_preferences.json` — server URL, token, positions
- `ca.pem` — optional PEM root CA for a self-signed HTTPS server

## If it does not start

Two log files matter, and they live in different folders:

- `ux0:data/ABSOR0001/boot.log` — written by this app. Its own data folder
  (`downloads/`, `cache/`, `support/`, `boot.log`) is keyed by the title id.
- `ux0:data/flutter-vita/app.log` — written by flutter-vita's engine/embedder.
  That folder is a **fixed, engine-wide path** hardcoded in the embedder for
  every Flutter Vita app (engine log, `stall.txt`, dev switches, bridge
  handoff); it is not this app's data directory. Dart `print` lines also land
  here, prefixed `absorb-vita: `, and the file is truncated on every launch.
  Previous runs are rotated to `ux0:data/flutter-vita/logs/`.

1. Check `ur0:data/libshacccg.suprx` exists — without it an app launches and draws nothing.
2. Copy `ux0:data/ABSOR0001/boot.log` off the card (VitaShell FTP):
   - **No file, and no `absorb-vita:` lines in `app.log`** — Dart `main` never ran (engine/GPU side).
   - **Stops after `main: dart started`** — the first frame was never presented.
   - **Stops after `boot: first frame presented`** — a plugin call hung; the next lines name it.
3. `ux0:data/flutter-vita/stall.txt` and `stall.log` hold the embedder's own stall report when a UI thread goes silent.

## Formats and limitations

| Item | Behaviour |
| --- | --- |
| MP3 | Playable via `sceAudiodec` |
| M4A / MP4 (AAC) | Playable via `sceAvPlayer` |
| WAV | Playable via the main audio port |
| FLAC | Playable: software `dr_flac` decoder in the plugin (8–48 kHz, mono/stereo), decoded to PCM |
| OGG Vorbis | Playable after the track finishes downloading: software `stb_vorbis` decoder (8–48 kHz, mono/stereo), decoded to PCM; seeking works |
| OGG Opus / ALAC / WMA / other | Not supported yet; download is blocked with a clear message |
| Ebooks / manga | CBZ/ZIP image archives and EPUB books open immediately with **Read**: pages/chapters are fetched on demand via HTTP Range (fast start, no full download). **Save offline** downloads the whole file to `ux0:data/ABSOR0001/ebooks/`. Horizontal rotates pages to landscape filling the screen and swipes sideways; Vertical keeps pages upright and swipes up/down; LTR/RTL option. Pages decoded at screen resolution and prefetched one page ahead. PDF/CBR not supported yet |
| Playback speed | Fixed at 1.0 (hardware limitation) |
| Streaming from server | MP3 and FLAC stream progressively from the growing `.part` file. M4A/M4B with the `moov` index at the front (faststart) stream progressively through `sceAvPlayer`; M4B files with the index at the end, WAV and OGG Vorbis auto-download first, then play. Nothing plays directly from a URL (`audioplayers_vita` / `sceAvPlayer` take local files) |
| Podcasts | Not covered by this client; library items and their audio tracks are listed |
| Not yet ported from Absorb | Collections/playlists, podcast episode views, multi-account, custom headers/proxies, rich EPUB layout/images, PDF/CBR reader. (Series, Authors, Narrators, Continue listening, search, bookmarks, sleep timer, manga/EPUB reader and OGG Vorbis are in.) |

Only one audio player can be active at a time on the Vita (single BGM port).

<a id="faststart-remux"></a>

### Making existing M4B/M4A/MP4 files stream immediately (optional, lossless)

MP3 and FLAC files on the server stream progressively right away. For
M4A/M4B/MP4 files, streaming starts straight away only when the MP4 `moov`
index sits **before** the audio `mdat` (the "faststart" layout). If the index is
at the end — common for Audible files and some rippers — the app has to
download the whole file before it can play.

You can rewrite just the MP4 container **without re-encoding** the audio:

```sh
# M4B output
ffmpeg -i book.m4b \
  -map 0:a -map 0:v? -map_chapters 0 -map_metadata 0 \
  -c copy -movflags +faststart -f ipod book.faststart.m4b

# M4A output (or use -f mp4 for a .mp4 file)
ffmpeg -i book.m4a \
  -map 0:a -map 0:v? -map_chapters 0 -map_metadata 0 \
  -c copy -movflags +faststart -f ipod book.faststart.m4a
```

- `-c copy` leaves the AAC audio packets bit-for-bit untouched; no quality is lost.
- Chapters, metadata and embedded cover art are copied (`-map 0:v?` copies
  attached cover images; `-map_chapters 0` keeps chapters).
- Check the output yourself (duration, chapters, cover, playback) and **keep a
  backup of the original until verified**.
- Replace the original on the server (or point Audiobookshelf at the new file)
  and run an Audiobookshelf library scan so it picks up the new file size.
- In a real 325-file M4A/M4B/MP4 library, 106 files had the index at the end;
  after this remux every one of them was faststart and streamed immediately.

If ffmpeg fails with `dimensions not set` on an old iTunes file, its embedded
cover stream has a malformed 0×0 header. Remux audio and chapters only
(`-map 0:a -map 0:v?` removed), or extract/repair the cover separately;
Audiobookshelf normally serves a separate cover image anyway.

This only helps MP4-family files with the index at the end. MP3/FLAC already
stream progressively; WAV and OGG Vorbis wait for completion; OGG Opus remains
unsupported.

### Adding more codecs

The Vita hardware decoders (`sceAudiodec`) cover MP3, AAC, ATRAC9 and CELP; audio
inside MP4/M4A goes through `sceAvPlayer`. FLAC and OGG Vorbis are decoded in
software by the bundled `dr_flac` and `stb_vorbis` decoders (pure C, no SIMD),
feeding PCM to `sceAudioOut` through the BGM port. Adding Opus would mean
bundling `libopus` (heavier on the 444 MHz Cortex-A9); ALAC/WMA would need
another decoder. The other option is converting the library to
MP3/M4A/FLAC/OGG Vorbis on the Audiobookshelf server.

## Networking / HTTPS

Plain HTTP works out of the box. HTTPS is supported by the Vita TLS stack
(BoringSSL with compiled-in Mozilla roots), so a normal certificate should
validate. For a self-signed home server:

1. Copy your CA certificate in PEM format to `ux0:data/ABSOR0001/ca.pem`.
2. In **Settings**, tap **Enable custom CA** (or just restart the app — the CA file is loaded on startup if present).

If the server is unreachable at startup, the app shows the cached library and
offline downloads still play normally.

## Building from source

Clone the repository and build with the flutter-vita toolchain. The build was
developed with the VitaSDK installation at
`~/.flutter-vita/vitasdk/sdk-snapshot-20260825.611.1`, Flutter 3.47.7, and the
flutter-vita toolchain (example paths below assume Flutter at
`/tmp/opencode/setup/flutter` and flutter-vita at `/tmp/opencode/flutter-vita`;
adjust to your setup):

```sh
git clone https://github.com/psychomantium/absorb-vita.git ~/absorb-vita
cd /tmp/opencode/flutter-vita
ANDROID_SDK_ROOT=/tmp/opencode/setup/android-sdk \
FLUTTER_ROOT=/tmp/opencode/setup/flutter \
./cli/flutter-vita build ~/absorb-vita --release
```

The build uses the local patches under `tools/` (a patched `gen_snapshot`
plus `--sim-use-hardfp` for the Vita ABI, the embedder IME caret patch) and
the modified `plugins/audioplayers_vita` copy. See
[CHANGELOG.md](CHANGELOG.md#development-notes) for the technical background.

Host checks:

```sh
cd ~/absorb-vita
/tmp/opencode/setup/flutter/bin/flutter analyze
/tmp/opencode/setup/flutter/bin/flutter test   # mock Audiobookshelf API + Range-resume test
```

## License and credits

Absorb Vita's own source code is released under the [MIT License](LICENSE).
Third-party components, credits, and license notices are in
[NOTICE.md](NOTICE.md). Release history is in [CHANGELOG.md](CHANGELOG.md).
The app is unofficial and not affiliated with Absorb, Audiobookshelf, or Sony
Interactive Entertainment.
