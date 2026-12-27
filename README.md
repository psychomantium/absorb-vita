# Absorb Vita

An unofficial, open-source Audiobookshelf client for the PlayStation Vita,
built with [`flutter-vita`](https://github.com/flutter-vita/flutter-vita). It
signs in to your Audiobookshelf server, browses libraries and covers,
**downloads audiobooks to `ux0:` with real streaming + resume**, plays them
offline, and syncs listening progress back to the server.

[![Latest release](https://img.shields.io/github/v/release/psychomantium/absorb-vita?label=release)](https://github.com/psychomantium/absorb-vita/releases/latest)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Project page](https://img.shields.io/badge/project-page-6EE7B7.svg)](https://psychomantium.github.io/absorb-vita/)

**Download:** [Latest VPK release](https://github.com/psychomantium/absorb-vita/releases/latest) · **Project page:** [psychomantium.github.io/absorb-vita](https://psychomantium.github.io/absorb-vita/) · **Source:** [psychomantium/absorb-vita](https://github.com/psychomantium/absorb-vita) · **Credits:** [NOTICE.md](NOTICE.md)

> Absorb Vita is an independent, unofficial project and is not affiliated with
> or endorsed by the Absorb project, Audiobookshelf, or Sony Interactive
> Entertainment. “PlayStation” and “PS Vita” are trademarks of Sony
> Interactive Entertainment.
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

### Snapshot compatibility (v1.2)

The first builds crashed the engine at start-up (error in
`ux0:data/flutter-vita/app.log`):

```
CreateRootIsolate failed: Wrong full snapshot version,
expected '7dec3574980b304ba1ebdfd5c5fecc36'
found    '0451907c2eaa8467e848c0067bfe8ed4'
```

The Vita engine is built from the flutter-vita Dart SDK fork (`dde9ec8a`),
while the only `gen_snapshot_armv7` available for a Linux host comes from the
stock Flutter 3.47.7 Android engine (`04bcd103`). The snapshot format itself is
identical between the two; only two strings recorded in the snapshot differ:

- the snapshot version hash (MD5 of 17 Dart VM source files), and
- the target-OS token in the feature string (`vita` vs `android`).

`tools/patch_gen_snapshot.py` patches the stock `gen_snapshot_armv7` to emit
those two values (`vita`, and the 5-byte length of `" vita"` at the inlined
`TextBuffer::AddString` call site). The patched compiler is installed at
`/tmp/opencode/flutter-vita/out/artifacts/flutter-engine-vita-3.47.7/host-linux-x64/gen_snapshot_armv7`
and `host-linux-x86_64/gen_snapshot_armv7`; the unpatched original is kept at
`/tmp/opencode/setup/gen_snapshot_original`.

### Hard-float FFI calls (v1.3)

Even with the snapshot loading, v1.2 crashed at the first frame in
`ParagraphBuilder::Create` (`Dart_IsNull(NULL)` from the tonic dispatcher). The
stock Android `gen_snapshot` generates **softfp** FFI C calls by default
(`sim_use_hardfp=false`, set from `DART_TARGET_OS_ANDROID`), while the Vita
engine is compiled with VitaSDK's hardfp ABI (`HostCPUFeatures::hardfp_supported
= true`). Doubles landed on the stack instead of `d0`/`d1`, so the handle
arguments after them were misread — a null pointer.

The build now invokes the compiler with **`--sim-use-hardfp`** (patched into
`/tmp/opencode/flutter-vita/tools/build-vita-app.sh`), which changes the
generated code so FFI native calls pass doubles in `d0`/`d1` like the engine
expects.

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

### Sign-in details (v1.5)

- Login uses Audiobookshelf's real endpoint **`POST /login`** (v1.4 mistakenly called `/auth/login`, producing a `Cannot POST /auth/login` HTML 404).
- Access + refresh tokens are stored; on a 401 the client calls `POST /auth/refresh` (`x-refresh-token`) and retries the request once.
- The server URL is normalized: missing scheme defaults to `http://`, a duplicate prefix from editing the prefilled field (`http://https://host`) is reduced to the real scheme, and trailing slashes are removed (base paths preserved).

Optional, only if you want to deploy builds over Wi-Fi with `flutter-vita run`: install `flutter-vita-bridge-<version>.vpk` from the [flutter-vita releases](https://github.com/flutter-vita/flutter-vita/releases/latest), start **Flutter Bridge**, then run `flutter-vita install ~/absorb-vita`.

## Using the app

- **D-pad / left stick** moves focus, **✕** activates, **○** goes back. Front and rear touch work too.
- **Library**: browse up to 50 items per library, switch library tabs, search by title/author/series, refresh.
- **Book details**: cover, author, duration, server listening progress, **Download / Resume / Pause / Delete / Play**.
- **Downloads**: shows every file's progress, size, speed state, error, and pause-all/resume-all. Interrupted downloads resume from the `.part` file with an HTTP `Range` request; no need to start over.
- **Player**: play/pause, ±30 s skip, chapter list, sync-now. Progress is written to `PATCH /api/me/progress/:id` every 20 s, on pause/seek/stop, and on completion. If the server is unreachable the position is queued locally and flushed on the next successful connection.
- **Settings**: server status, storage used, download folder (change / move existing downloads), pending progress sync, custom CA toggle, auto-dim, sign out.

Data is stored under `ux0:data/ABSOR0001/`:
- `downloads/manifest.json` — index of downloaded books/tracks (the audio files
  themselves default to `ux0:music/Audiobooks/<book>/`; change the destination
  and move existing files in **Settings → Download folder**)
- `downloads/` — legacy default audio folder (used if selected or as fallback)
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

## What is in v1.17

- **License/compliance packaging**:
  - The app's MIT `LICENSE`, `NOTICE.md`, and flutter-vita's zlib
    `LICENSE`/`NOTICE` are bundled inside the VPK as app assets.
  - **Settings → About → Licenses & notices** opens the bundled license texts
    in-app.
  - The modified `plugins/audioplayers_vita` copy is now plainly marked as an
    altered version of flutter-vita's plugin in its source headers, pubspec,
    and README, with the upstream zlib license included in that folder.

## What is in v1.16

- Added a clear personal-use notice to the README, project page, third-party
  notices, and in-app Settings → About: Absorb Vita is a personal hobby project
  made for personal use only, to enjoy the author's own books on the PS Vita.
  It includes/distributes no books or server content.

## What is in v1.15

- **Configurable download folder + move existing downloads**:
  - New downloads default to **`ux0:music/Audiobooks`**, with each book in a
    readable subfolder such as `The Hobbit [0a1b2c3d]` (title + short item id).
    If that path cannot be created, the app falls back to
    `ux0:data/ABSOR0001/downloads`.
  - **Settings → Download folder → Change folder** lets you pick a preset
    (`ux0:music/Audiobooks`, the old app-data folder, or the current path) or
    enter any custom Vita device path such as `ux0:music/Audiobooks` or
    `ux0:data/ABSOR0001/downloads`.
  - **Move existing downloads** relocates all downloaded, partial (`.part`)
    and sidecar (`.part.size`) files to the currently selected folder, updates
    the download manifest paths, and leaves entries already in place alone.
    Destinations are never overwritten; moves on the same memory card are
    atomic renames, with a chunked copy fallback for cross-device moves.
  - Download metadata (the manifest) stays in
    `ux0:data/ABSOR0001/downloads/manifest.json`, so upgrading preserves the
    list of downloaded books regardless of the chosen folder.
  - Deleting a book removes its files and cleans up its empty subfolder, even
    after the files were moved.

## What is in v1.14

- **Progressive M4A/M4B/AAC streaming** (faststart files whose `moov` index
  precedes the audio `mdat`):
  - The Dart player probes the `.part` file's top-level MP4 boxes once ~256 KB
    has arrived. If `moov` comes first, it hands the growing `.part` to
    `sceAvPlayer` once `moov` + 256 KB is present and writes the final byte
    size to a `.part.size` sidecar.
  - The patched `audioplayers_vita` gives `sceAvPlayer` a full-size hint and a
    blocking `readOffset` callback that sleeps at the current EOF while the
    `.part` still exists, so playback starts before the whole file is on the
    card and continues as the downloader writes it.
  - If an M4B has its `moov` index at the end (after `mdat`), it cannot be
    played progressively; the player says so in the buffering line and waits
    for the complete file, as before. WAV still waits for completion too.
  - Seeking inside a still-growing M4A is disabled through the existing
    "seek after this track finishes downloading" notice; seeks to a later
    resume point wait for the file first.
- The old behavior (everything waiting for the full download) was because only
  MP3 and FLAC were on the progressive path, while most Audiobookshelf books
  are `.m4b`/`.m4a`.

## What is in v1.13

- **Original Absorb Vita artwork** (open book + headphones emblem, dark
  slate/mint/blue palette), generated by `tools/make_art.py`:
  - `vita/livearea/icon0.png` (128x128), `bg0.png` (840x500),
    `startup.png` (280x158), all 8-bit indexed for the LiveArea promoter.
  - `vita/splash.png` (960x544) for the boot splash and system-loading
    `pic0.png`; the build packs it to `splash.bin` (~122 KB).
  - `pubspec.yaml` now sets `vita.livearea: vita/livearea` and
    `vita.splash: vita/splash.png`.
- **Important for existing installs:** the Vita shell reads the LiveArea
  bubble art (`icon0/bg0/startup`) only when a title is first installed.
  Installing v1.13 over the old one updates the in-app boot splash
  (`pic0.png`/`splash.bin`) immediately, but the home-screen bubble keeps the
  old Flutter logo until the title is deleted and reinstalled. Back up
  `ux0:data/ABSOR0001/` first (login, downloads, cache live there), then delete
  the Absorb Vita bubble, reinstall the VPK, and restore the data folder if the
  deletion removed it.

## What is in v1.12

- **Sleep timer** in the Player (Sleep button): Off, 5 / 15 / 30 / 45 / 60
  minutes, or **End of chapter**. At expiry playback pauses (the app stays
  open); the remaining time/countdown is shown under the chapter title.
  Opening another book or pressing Stop cancels it.
- **Bookmarks** (Bookmarks button): add a bookmark at the current position
  (chapter title stored), list them newest-first, jump to one, or delete one.
  Stored locally per book (`abs_vita.bookmarks.<itemId>` in prefs); up to 50
  per book, de-duplicated within 2 seconds.
- **Touch seek bar** in the Player: tap anywhere on the progress bar to jump
  or drag horizontally; works with the front touchscreen, and while dragging
  the bar previews the target instead of fighting the position poll. Seeking
  inside a still-downloading streaming `.part` track shows the existing
  "seek after download" notice.
- **Richer book details**: subtitle, “Narrated by …”, publisher, year, genres,
  chapter count, and the book description (“About this book”, 12 lines with
  Show more / Show less). Metadata is parsed from `metadata.narrators`,
  `publisher`, `publishedYear`, `genres`, `subtitle` and cached for offline.
- **Remembered state across restarts**: selected library, Library tab
  (Books / Series / Authors / Narrators), book sort + direction, and progress
  filter are stored in preferences; the last used tab/sort is restored.
- **Offline progress retry**: pending progress entries are also flushed on
  library refresh, pending entries are retried after a successful progress
  sync, and every `_syncNow` success clears the queue when possible.
- **Chapter sheet**: current chapter highlighted with a volume icon and each
  chapter's duration.
- Build environment note: `/tmp/opencode` was cleared between sessions; this
  release rebuilt the toolchain from Flutter 3.47.7 (extracted to
  `/tmp/opencode/setup/flutter`), flutter-vita master, engine artifact
  `059e1168`, a freshly patched `gen_snapshot` (`tools/patch_gen_snapshot.py`
  + `--sim-use-hardfp` in `tools/build-vita-app.sh`), and applied
  `tools/embedder_ime_selection.patch` to the embedder submodule.

## What is in v1.11

- **Faster artwork while scrolling**
  - One reusable keep-alive `HttpClient` for covers/series thumbnails/author
    photos instead of a fresh TLS connection per image.
  - In-memory artwork path cache; tiles resolve covers synchronously in
    `initState` (no async flash or memory-card `stat` on every recycle).
  - Misses (missing cover / offline) are remembered for 3 minutes so scrolling
    does not keep re-requesting the same image; library refresh clears them.
  - Background prefetch of the first 24 covers of the selected library and the
    Continue-listening shelf, in page order, interleaved with on-screen
    requests.
  - `CachedCover` avoids a per-build `existsSync` and renders a single placeholder
    icon (no `Text` widget per pending tile); decoded images are downsampled
    with `cacheWidth` to their tile width.
  - All book views now share one 200 px cover cache file per book instead of
    separate 120/200 px copies.
- Rear-touch scroll (`RearTouch.scroll`) continues to work for vertical lists;
  it is enabled in the app's console settings.

## What is in v1.10

- **Automatic screen dim** (Settings → Screen & battery → Auto-dim screen
  after): Off / 30 s / 1 min / 2 min / 5 min (default **1 min**).
  - After that much time with no button or touch, the backlight drops to its
    lowest level (21 via `sceAVConfigSetDisplayBrightness`), saving battery
    while listening, without pausing playback or downloads.
  - Any button or touch restores the previous screen brightness and resets the
    timer. While dimmed, PadMode.focus is parked and input is muted, so the
    first press only wakes the screen and does not activate a button or
    shortcut by accident. Touches on a dimmed screen are absorbed the same way.
  - The app reads the system brightness from `/CONFIG/DISPLAY` `brightness`
    and restores that value; it never changes the system preference.
  - Implemented as a small local plugin, `plugins/screen_vita`
    (`vita/screen` channel, `SceAVConfig_stub` + `SceRegistryMgr_stub`).
  - Note: this does not defeat the Vita's sleep; pressing Power/standby still
    suspends the app, and leaving the app still stops playback (see controller
    background limits), but while Absorb Vita is open the screen no longer
    stays bright the whole time.

## What is in v1.9

- **Continue listening** shelf on the Books tab: up to 15 in-progress books
  (`filter=progress.in-progress`, sorted by latest progress update) with cover,
  title and progress bar; tap to open the book.
- **Server-side library search**: with the search field open, typing queries
  `GET /api/libraries/:id/search` (debounced) and shows grouped results:
  Books, Series and Authors; each result opens the book, series or author.
  Offline, the search field keeps the old local filtering.
- **Narrators tab** alongside Books / Series / Authors, from
  `GET /api/libraries/:id/narrators` (falls back to the library's filterdata
  narrator names). Sort by Name A–Z / Z–A / Most books; tapping opens the
  narrator's books (`filter=narrators.<base64 name>`).

## What is in v1.8

- **Books / Series / Authors tabs** in the library (right under the library
  selector).
  - **Series**: `/api/libraries/:id/series`, with Name A–Z / Name Z–A /
    Recently added sorting, series thumbnails from the first book's cover,
    book count and total duration. Tapping a series lists its books in series
    sequence order (`filter=series.<base64 id>`, sorted by
    `media.metadata.series.sequence`).
  - **Authors**: `/api/libraries/:id/authors`, with Name A–Z / Name Z–A /
    Most books / Recently added sorting and author photos from
    `/api/authors/:id/image`. Tapping an author lists their books
    (`filter=authors.<base64 id>`).
  - Both lists page as you scroll (100 at a time), and their book lists page
    50 at a time. The view chips always show the selected tab; the helper
    buttons (prev/next chapter etc.) stay unchanged.
  - Series and author images are stored in the same bounded `cache/covers`
    folder as book covers (now up to 200 files).

## What is in v1.7

- **Controller shortcuts** (in addition to D-pad/stick focus, ✕ activate, ○ back):
  - Library: `L`/`R` previous/next library, `△` sort sheet, `□` refresh,
    `SELECT` Downloads, `START` Player.
  - Book details: `START` play/stream, `□` download or pause/resume download.
  - Player: `START` play/pause, `L`/`R` seek −30 s/+30 s, `△`/`□` previous/next
    chapter, `SELECT` chapter list. A hint line is shown in the player.
- **FLAC playback** via a bundled software decoder (`dr_flac`, public
  domain/MIT-0) compiled into the local `audioplayers_vita` plugin: decoded to
  PCM and played on the BGM port, including progressive streaming from a
  `.part` file. FLAC is now a playable/downloadable format alongside
  MP3/M4A/AAC/WAV. Still unsupported: OGG Vorbis, Opus, ALAC/WMA.

## What is in v1.6

- **Sorting & filtering**: library grid sorts by Recently added, Title, Author,
  Duration, Progress or Last updated (tap a sort again to reverse). Filter chips:
  All, In progress, Finished, Not started, Downloaded. Server sorting/filtering
  is used when online; cached libraries are sorted/filtered locally. Libraries
  page in 50 items as you scroll.
- **Play without pre-downloading** ("Play (stream)") on every book:
  - downloads missing tracks automatically and starts playback as soon as the
    current track is ready;
  - MP3 streams progressively from the `.part` file while the rest downloads
    (patched `audioplayers_vita` waits for bytes at EOF and refreshes its
    size/frame estimate when seeking);
  - M4A/AAC and WAV wait for the current track's download to finish before
    playing (the Vita's `sceAvPlayer` needs a complete file).
  - Seeking on a track that is still downloading is disabled with a message
    until the track completes.
- **Text input caret fix** (embedder patch): tapping inside a TextField now
  moves libime's caret via `sceImeSetCaret`, so typing in the middle of a URL
  inserts there instead of jumping to the end. `SCE_IME_EVENT_UPDATE_CARET` is
  also forwarded to Flutter.
- Patches kept in `tools/`: `audioplayers_streaming.patch`,
  `embedder_ime_selection.patch`. The app now depends on the local plugin copy
  in `plugins/audioplayers_vita/`.

## Formats and limitations

| Item | Behaviour |
| --- | --- |
| MP3 | Playable via `sceAudiodec` |
| M4A / MP4 (AAC) | Playable via `sceAvPlayer` |
| WAV | Playable via the main audio port |
| FLAC | Playable: software `dr_flac` decoder in the plugin (8–48 kHz, mono/stereo), decoded to PCM |
| OGG Vorbis / Opus / other | Download is blocked with a clear message; no decoder is bundled yet |
| Playback speed | Fixed at 1.0 (hardware limitation) |
| Streaming from server | MP3 and FLAC stream progressively from the growing `.part` file. M4A/M4B with the `moov` index at the front (faststart) stream progressively through `sceAvPlayer`; M4B files with the index at the end and WAV auto-download first, then play. Nothing plays directly from a URL (`audioplayers_vita` / `sceAvPlayer` take local files) |
| Podcasts / ebooks | Not covered by this client; it lists library items and their audio tracks |
| Not yet ported from Absorb | Collections/playlists, ebook reader, podcast episode views, multi-account, custom headers/proxies. (Series, Authors, Narrators, Continue listening, search, bookmarks and sleep timer are in.) |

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
stream progressively; WAV still waits for completion; OGG Vorbis/Opus remains
unsupported.

### Adding more codecs

The Vita hardware decoders (`sceAudiodec`) cover MP3, AAC, ATRAC9 and CELP; audio
inside MP4/M4A goes through `sceAvPlayer`. FLAC is decoded in software by the
bundled `dr_flac` (pure C, no SIMD requested). Adding OGG Vorbis or Opus would
mean bundling another software decoder into the plugin and feeding its PCM to
`sceAudioOut` the same way (`stb_vorbis` for Vorbis, `libopus` for Opus); the
444 MHz Cortex-A9 makes Vorbis plausible and Opus heavier, and both need
careful buffering to survive decoding in real time. ALAC/WMA would need a third
decoder. The other option is converting the library to MP3/M4A/FLAC on the
Audiobookshelf server.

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

Host checks:

```sh
cd ~/absorb-vita
/tmp/opencode/setup/flutter/bin/flutter analyze
/tmp/opencode/setup/flutter/bin/flutter test   # mock Audiobookshelf API + Range-resume test
```

## License and credits

Absorb Vita's own source code is released under the [MIT License](LICENSE).
Third-party components, credits, and license notices are in
[NOTICE.md](NOTICE.md). The app is unofficial and not affiliated with Absorb,
Audiobookshelf, or Sony Interactive Entertainment.
