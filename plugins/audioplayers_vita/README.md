# audioplayers_vita (Absorb Vita modified copy)

This folder is a **modified copy** of flutter-vita's `audioplayers_vita`
plugin:

- Upstream: <https://github.com/flutter-vita/flutter-vita>
- License: zlib — see [LICENSE](LICENSE) (copied from flutter-vita) and
  [`third_party/flutter-vita/NOTICE`](../../third_party/flutter-vita/NOTICE)
- Modifications for Absorb Vita:
  - progressive `.part` streaming for MP3/FLAC/AAC files while downloading
  - wait-at-EOF behavior and stream size hints for `sceAvPlayer`
  - seek/duration fixes and local Vita playback integration
  - OGG Vorbis software decoding through `stb_vorbis.c` (public domain/MIT,
    see its license statement and `NOTICE.md` / `NOTICE`)
  - see `tools/audioplayers_streaming.patch` for a diff against upstream

This is an altered version and is not the original flutter-vita source.
