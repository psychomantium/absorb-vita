# Changelog

Notable changes and development history for Absorb Vita.
The README keeps the current usage/install details; older release
notes and technical background live here.

## What is in v1.23

- **Rear touch disabled globally**: `main.dart` now configures
  `RearTouch.none` instead of `RearTouch.scroll`, so swiping the back of the
  Vita no longer scrolls/turns pages or interferes while playing audiobooks
  or reading ebooks/manga.
- **Screen lock** for the Player and Manga/ebook Reader:
  - New lock icon in the top bar (`Icons.lock_outline`).
  - While locked: front touch is absorbed by a full-screen lock overlay,
    `PadMode.none` stops D-pad / ✕ / ○ focus activation and back navigation,
    and screen pad shortcuts are ignored.
  - The overlay shows book title/chapter or page and instructs
    **“Hold SELECT for ~1 second to unlock”** (1.2 s hold verified with
    `VitaPad.read()` so a single accidental tap does not unlock).
  - Unlocking restores `PadMode.focus`; auto-dim still works while locked
    (waking from dim does not re-enable pad focus until unlocked).
  - Lock button focus is cleared on lock/unlock to avoid accidentally
    re-locking with ✕ after unlock.

## What is in v1.22

- **Much faster ebook/manga loading**:
  - **Read opens immediately over Wi-Fi** using HTTP Range requests: the app
    fetches only the ZIP central directory, requested page/chapter data (and
    local headers) instead of downloading a 100–400 MB CBZ first.
  - **Save offline** remains as a separate button in book details (resumable
    full download to `ux0:data/ABSOR0001/ebooks/`); locally saved files still
    open instantly offline.
  - **Screen-resolution page decoding**: CBZ images are decoded at ~800 px
    (horizontal) / ~560 px (vertical) height instead of 1400 px, reducing
    decode time and memory by ~3–6×.
  - **Async page loading + prefetch**: pages show a loading indicator while
    reading/decompressing, the next/previous page bytes are prefetched, and
    page reads no longer block the reader opening.
  - Remote ZIP reader (`lib/remote_zip_reader.dart`) shares the pure-Dart ZIP
    parser with local files; EPUB chapter reads are async too.
  - Library list ebook downloads/reader tests extended for remote Range
    reading.

## What is in v1.21

- **Cross-app listening progress fix**:
  - Library list responses from Audiobookshelf do not contain user progress;
    the app now fetches `GET /api/me/progress` and merges it onto every book.
  - Progress now shows on library tiles, drives the **In Progress** filter and
    **Progress** sort, and powers the **Continue listening** shelf (including
    progress updated by other Audiobookshelf apps).
  - Progress is refreshed on startup, manual refresh, app resume, after
    returning from a book, and every 2 minutes while the library is open.
  - Local playback updates the library/Continue shelf immediately when
    playback syncs (every ~20 s / pause / seek / finish), even if the server
    request is retried later offline.
  - Opening a book (`GET /api/items/:id?include=progress`) also updates the
    cached library immediately.
  - Includes the v1.20 automatic update checker, so v1.20 installs detect and
    download v1.21 automatically.

## What is in v1.20

- **Automatic update checks**:
  - On startup (at most once every 24 hours) the app checks the latest GitHub
    Release from `https://api.github.com/repos/psychomantium/absorb-vita/releases/latest`
    and compares it with the built-in version (`lib/version.dart`).
  - If a newer release exists, a banner appears at the top of the library and
    an **Updates** card in Settings shows **Update vX.Y** with release notes.
  - **Download VPK** downloads `absorb_vita.vpk` directly to
    `ux0:data/ABSOR0001/updates/` (resumable `.part` download, progress shown).
    The dialog then tells you to install it from VitaShell; same-title
    installation keeps login/downloads/settings.
  - **Settings → Updates** has a **Check now** button and an on/off switch for
    automatic checks. Manual checks show “Up to date” or errors; automatic
    checks fail silently and never block startup.
  - A **Skip this version** button hides that release's banner.
  - Version bumped to **1.20**.

## What is in v1.19

- **Reader view fix**: **Horizontal** view now rotates pages 90° into an
  actual landscape layout that fills the screen (comics/images and EPUB text
  pages) and swipes sideways; **Vertical** keeps upright pages swiping
  up/down. The toolbar/△ toggle switches between the two, and □ / the
  `LTR →` / `← RTL` button chooses page order for manga.

## What is in v1.18

- **OGG Vorbis playback**: added the `stb_vorbis` software decoder
  (public domain/MIT) to `plugins/audioplayers_vita`, decoded to PCM on the
  BGM port like FLAC, with duration and seeking. OGG Vorbis files download
  fully (or Play-stream downloads then plays) before playback. OGG Opus, ALAC
  and WMA remain unsupported.
- **Manga & ebook reader**:
  - **Books** library items with an ebook attachment (CBZ/ZIP comic archives
    and EPUB books) now show **Read** in book details and download to
    `ux0:data/ABSOR0001/ebooks/` with resumable Range downloads.
  - Pure-Dart ZIP reader (`lib/zip_reader.dart`) reads one page at a time from
    the archive instead of loading a whole manga volume into RAM; natural page
    sorting (`page2` before `page10`), skipping `__MACOSX`/AppleDouble entries.
  - Reader (`lib/screens/ebook_reader_screen.dart`) supports **swipe page
    turning** in Horizontal or Vertical mode via the toolbar toggle, **LTR /
    RTL** toggle for manga, and D-pad / L / R page turning (△ toggles
    Horizontal/Vertical, □ toggles RTL on comics). Page/view preferences are
    saved per item.
  - EPUB parsing (`lib/ebook_parser.dart`) reads `container.xml` → OPF
    manifest/spine, extracts readable text from XHTML in spine order, and
    paginates it into swipeable pages.
  - CBZ/EPUB download and parsing covered by integration tests.
- **Credits:** README, NOTICE, GitHub Page and in-app About now state that
  Absorb Vita is based on the [Absorb app](https://github.com/pounat/absorb)
  by pounat (UX/features), as an independent native PS Vita implementation
  with no Absorb source code or assets included.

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

<a id="development-notes"></a>

## Earlier development notes (v1.2–v1.5)

Why the build needs a patched snapshot compiler, hard-float FFI flags,
and the sign-in endpoint fixes from early versions:

## Snapshot compatibility (v1.2)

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

## Hard-float FFI calls (v1.3)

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

## Sign-in details (v1.5)

- Login uses Audiobookshelf's real endpoint **`POST /login`** (v1.4 mistakenly called `/auth/login`, producing a `Cannot POST /auth/login` HTML 404).
- Access + refresh tokens are stored; on a 401 the client calls `POST /auth/refresh` (`x-refresh-token`) and retries the request once.
- The server URL is normalized: missing scheme defaults to `http://`, a duplicate prefix from editing the prefilled field (`http://https://host`) is reduced to the real scheme, and trailing slashes are removed (base paths preserved).
