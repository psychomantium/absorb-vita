#!/usr/bin/env python3
"""Read-only Audiobookshelf check: are your books fine for Vita streaming?

For every audio file in every library it reads only file headers / box headers
via HTTP Range requests (no full downloads) and reports:

  * the real container (MP3 / FLAC / WAV / MP4/M4A/M4B / OGG ...),
  * for MP4-family files, whether the moov atom is before the audio mdat
    (faststart, already streamable) or at the end (needs lossless remux),
  * whether the codec is playable on the PS Vita,
  * if a lossless `ffmpeg -c copy -movflags +faststart` remux will make it
    progressively streamable,
  * anything that needs a transcode (lossy) or cannot be fixed by remuxing.

Usage:
  python3 tools/check_remux.py --url http://192.168.1.50:1337 --token YOUR_API_TOKEN
  python3 tools/check_remux.py --url https://abs.example --username me --password secret
  ABS_URL=... ABS_TOKEN=... python3 tools/check_remux.py

The token needs read access (a normal user's API token is enough). API token:
Audiobookshelf web UI -> Settings -> Users -> your user -> API Token.
Outputs a summary + detailed problems to stdout and writes remux_report.csv.
"""
from __future__ import annotations

import argparse
import concurrent.futures
import csv
import getpass
import json
import os
import ssl
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request

PLAYABLE_CODECS = {'mp3', 'aac', 'flac', 'wav', 'pcm_s16le', 'pcm_s24le', 'pcm_u8'}
# Codecs that could be copied into MP4/M4A but the Vita's sceAvPlayer does
# not decode as an m4b; these need a lossless transcode (e.g. ALAC -> FLAC).
NON_VITA_IN_MP4 = {'alac', 'opus', 'vorbis', 'ac3', 'eac3', 'dts', 'mp3float'}
# Codecs that cannot be put into MP4 by plain remux, or are not Vita-playable.
LOSSY_ONLY = {'vorbis', 'opus', 'mp3', 'aac'}


class Abs:
    def __init__(self, base: str, token: str, insecure: bool = False):
        base = base.strip().rstrip('/')
        if not base.startswith(('http://', 'https://')):
            base = 'http://' + base
        self.base = base
        self.token = token
        self.context = ssl._create_unverified_context() if insecure else None

    def _open(self, url: str, headers: dict | None = None, timeout: float = 30):
        req = urllib.request.Request(url, headers=headers or {})
        if self.context is not None and url.startswith('https://'):
            return urllib.request.urlopen(req, timeout=timeout, context=self.context)
        return urllib.request.urlopen(req, timeout=timeout)

    def json(self, path: str, query: dict | None = None, method: str = 'GET', body=None):
        url = self.base + path
        if query:
            sep = '&' if '?' in url else '?'
            url += sep + urllib.parse.urlencode(
                {k: v for k, v in query.items() if v is not None},
                doseq=True,
            )
        headers = {'Accept': 'application/json'}
        if self.token:
            headers['Authorization'] = f'Bearer {self.token}'
        data = None
        if body is not None:
            data = json.dumps(body).encode('utf-8')
            headers['Content-Type'] = 'application/json'
        req = urllib.request.Request(url, data=data, headers=headers, method=method)
        try:
            with self._open(url, headers=headers) if method == 'GET' else self._open_req(req):
                pass
        except Exception:
            pass
        req = urllib.request.Request(url, data=data, headers=headers, method=method)
        try:
            with self._open_req(req) as resp:
                raw = resp.read()
                if not raw:
                    return {}
                return json.loads(raw.decode('utf-8', 'replace'))
        except urllib.error.HTTPError as e:
            detail = ''
            try:
                detail = e.read(200).decode('utf-8', 'replace')
            except Exception:
                pass
            raise RuntimeError(f'HTTP {e.code} for {path}: {detail}') from None

    def _open_req(self, req: urllib.request.Request, timeout: float = 30):
        if self.context is not None and req.full_url.startswith('https://'):
            return urllib.request.urlopen(req, timeout=timeout, context=self.context)
        return urllib.request.urlopen(req, timeout=timeout)

    def file_headers(self, url: str) -> tuple[int, bytes, int | None]:
        """Fetch the first 64 KiB of a file with Range."""
        token_part = urllib.parse.urlencode({'token': self.token}) if self.token else ''
        if token_part and '?' not in url and 'token=' not in url:
            url = url + '?' + token_part
        elif token_part and 'token=' not in url:
            url = url + '&' + token_part
        req = urllib.request.Request(url, headers={
            'Range': 'bytes=0-65535',
            'Accept': '*/*',
            'Authorization': f'Bearer {self.token}' if self.token else '',
        })
        try:
            with self._open_req(req, timeout=30) as resp:
                status = resp.status
                headers = {k.lower(): v for k, v in resp.headers.items()}
                total = headers.get('content-range', '')
                total_size = None
                if '/' in total:
                    try:
                        total_size = int(total.rsplit('/', 1)[1])
                    except ValueError:
                        pass
                elif status == 200 and headers.get('content-length'):
                    try:
                        total_size = int(headers['content-length'])
                    except ValueError:
                        pass
                data = resp.read(65536)
                return status, data, total_size
        except urllib.error.HTTPError as e:
            raise RuntimeError(f'HTTP {e.code} fetching file') from None

    def range_bytes(self, url: str, start: int, length: int) -> bytes:
        token_part = urllib.parse.urlencode({'token': self.token}) if self.token else ''
        if token_part and 'token=' not in url:
            url = url + ('&' if '?' in url else '?') + token_part
        req = urllib.request.Request(url, headers={
            'Range': f'bytes={start}-{start + length - 1}',
            'Accept': '*/*',
            'Authorization': f'Bearer {self.token}' if self.token else '',
        })
        try:
            with self._open_req(req, timeout=30) as resp:
                if resp.status == 206:
                    return resp.read(length)
                if resp.status == 200 and start == 0:
                    return resp.read(length)
                # Server ignored Range: only bytes from offset 0 are available.
                data = resp.read(start + length)
                return data[start:start + length]
        except Exception:
            return b''


def detect_container(head: bytes) -> str:
    if len(head) >= 4 and head[:4] == b'fLaC':
        return 'flac'
    if len(head) >= 12 and head[:4] == b'RIFF' and head[8:12] == b'WAVE':
        return 'wav'
    if len(head) >= 12 and head[4:8] == b'ftyp':
        return 'mp4'
    if len(head) >= 4 and head[:4] == b'OggS':
        return 'ogg'
    if len(head) >= 3 and head[:3] == b'ID3':
        return 'mp3'
    if len(head) >= 2 and head[0] == 0xFF and (head[1] & 0xE0) == 0xE0:
        return 'mp3'
    # MP3 with a leading APE/ID3v1 or junk: look for a valid frame sync.
    for i in range(0, min(len(head) - 3, 4096)):
        if head[i] == 0xFF and (head[i + 1] & 0xE0) == 0xE0:
            return 'mp3'
    if len(head) >= 4 and head[:4] in (b'wvpk', b'MAC ', b'AMR\n'):
        return 'other'
    return 'unknown'


def mp4_layout(api: Abs, url: str, head: bytes, total_size: int | None) -> tuple[str, list[tuple[str, int, int | None]]]:
    """Return ('moov-first' | 'moov-last' | 'unknown', top-level boxes)."""
    boxes: list[tuple[str, int, int | None]] = []
    pos = 0
    head_len = len(head)
    for _ in range(64):
        header = bytearray()
        if pos + 8 <= head_len:
            header = bytearray(head[pos:pos + 8])
        else:
            header = bytearray(api.range_bytes(url, pos, 8))
        if len(header) < 8:
            return 'unknown', boxes
        size = int.from_bytes(header[0:4], 'big')
        typ = bytes(header[4:8]).decode('latin1')
        hdr_len = 8
        box_size: int | None = size
        if size == 1:
            ext_off = pos + 8
            if ext_off + 8 <= head_len:
                ext = head[ext_off:ext_off + 8]
            else:
                ext = api.range_bytes(url, ext_off, 8)
            if len(ext) < 8:
                boxes.append((typ, pos, None))
                return 'unknown', boxes
            box_size = int.from_bytes(ext, 'big')
            hdr_len = 16
        elif size == 0:
            box_size = None  # extends to EOF
        boxes.append((typ, pos, box_size))
        if typ == 'moov':
            return 'moov-first', boxes
        if typ == 'mdat':
            return 'moov-last', boxes
        if box_size is None or box_size < hdr_len:
            return 'unknown', boxes
        pos += box_size
        if total_size is not None and pos >= total_size:
            return 'unknown', boxes
    return 'unknown', boxes


def normalize_codec(codec: str, mime: str) -> str:
    c = (codec or '').lower().strip()
    m = (mime or '').lower()
    if c in ('aac', 'mp4a', 'aac_latm', 'aac_he', 'aac_he_v2'):
        return 'aac'
    if c in ('mp3', 'mp3float', 'libmp3lame', 'mpeg'):
        return 'mp3'
    if c in ('flac',):
        return 'flac'
    if c in ('pcm_s16le', 'pcm_s24le', 'pcm_u8', 'pcm', 'wav'):
        return 'wav'
    if c in ('alac',):
        return 'alac'
    if c in ('opus',):
        return 'opus'
    if c in ('vorbis', 'ogg'):
        return 'vorbis'
    if 'flac' in m:
        return 'flac'
    if 'mpeg' in m or 'mp3' in m:
        return 'mp3'
    if 'mp4' in m or 'm4a' in m or 'm4b' in m or 'aac' in m:
        return 'aac' if not c else c
    if 'wav' in m:
        return 'wav'
    if 'ogg' in m:
        return 'ogg'
    return c or 'unknown'


def analyze_file(api: Abs, job: dict) -> dict:
    """job has library/book/track info and file url."""
    out = dict(job)
    out['container'] = 'unknown'
    out['layout'] = ''
    out['playable'] = ''
    out['progressive'] = ''
    out['remux_lossless'] = ''
    out['action'] = ''
    try:
        status, head, total = api.file_headers(job['file_url'])
        out['http_status'] = status
        if total and not out.get('size'):
            out['size'] = total
        container = detect_container(head)
        out['container'] = container
        codec = normalize_codec(job.get('codec', ''), job.get('mime', ''))
        out['detected_codec'] = codec

        # Label common audiobook containers accurately.
        if container == 'mp4':
            layout, boxes = mp4_layout(api, job['file_url'], head, total)
            out['layout'] = layout
            out['boxes'] = ' '.join(f'{t}({s})' for t, _, s in boxes[:6])
            ftyp = ''
            if len(head) >= 12 and head[4:8] == b'ftyp':
                ftyp = head[8:12].decode('latin1', 'replace')
            out['brand'] = ftyp
            # M4B brand is often 'M4B ' or 'M4A ' or 'isom'; all MP4.
            ext = (job.get('filename') or '').lower()
            if ext.endswith('.m4b'):
                out['container'] = 'm4b'
            elif ext.endswith('.m4a'):
                out['container'] = 'm4a'
        else:
            layout = ''

        c = container
        # Playability on the Vita (after any remux).
        if c == 'mp3':
            playable = True
            progressive = True
            # MP3 is always safe for progressive playback.
            action = 'none — MP3 streams progressively'
            remux = 'not needed'
        elif c == 'flac':
            playable = True
            progressive = True
            action = 'none — FLAC streams progressively'
            remux = 'not needed'
        elif c == 'wav':
            playable = True
            progressive = False
            action = 'plays after full download; optional lossless compress to FLAC for progressive playback'
            remux = 'lossless WAV→FLAC (optional)'
        elif c in ('mp4', 'm4a', 'm4b'):
            # Actual codec check with server metadata.
            if codec == 'aac':
                playable = True
            elif codec == 'mp3':
                playable = True  # container may work; warn if not
            else:
                playable = False
            if layout == 'moov-first':
                progressive = playable
                if playable:
                    action = 'none — already faststart and Vita-playable'
                    remux = 'not needed'
                else:
                    action = f'codec {codec} is not Vita-playable; lossless transcode to FLAC needed (not remux)'
                    remux = 'no (transcode needed)'
            elif layout == 'moov-last':
                progressive = False
                if playable:
                    action = 'lossless remux with -c copy -movflags +faststart makes it progressive'
                    remux = 'yes'
                elif codec == 'alac':
                    action = 'ALAC is not Vita-playable; lossless transcode ALAC→FLAC needed (not remux)'
                    remux = 'no (transcode needed)'
                else:
                    action = f'codec {codec} not Vita-playable; transcode needed (not lossless)'
                    remux = 'no (transcode needed)'
            else:
                progressive = False
                action = 'could not read MP4 box layout; check file'
                remux = 'unknown'
        elif c == 'ogg':
            # Ogg can be Vorbis or Opus; neither plays on the Vita.
            playable = False
            progressive = False
            if codec == 'flac':
                action = 'Ogg FLAC: lossless remux to .flac could make it playable'
                remux = 'maybe (repack to FLAC)'
            else:
                action = f'Ogg/{codec} is not Vita-playable; lossy transcode to AAC/MP3 needed'
                remux = 'no (lossy transcode needed)'
        else:
            playable = False if c != 'unknown' else False
            progressive = False
            action = 'unknown/unsupported container or codec; transcode needed'
            remux = 'no'

        out['playable'] = 'yes' if playable else 'no'
        out['progressive'] = 'yes' if progressive else 'no'
        out['remux_lossless'] = remux
        out['action'] = action
    except urllib.error.HTTPError as e:
        out['action'] = f'HTTP {e.code} fetching file'
        out['error'] = str(e)
    except Exception as e:
        out['action'] = f'error: {e}'
        out['error'] = repr(e)
    return out


def pick_tracks(item: dict) -> list[dict]:
    media = item.get('media') or {}
    tracks = media.get('tracks') or []
    return [t for t in tracks if isinstance(t, dict)]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--url', default=os.environ.get('ABS_URL', ''))
    parser.add_argument('--token', default=os.environ.get('ABS_TOKEN', ''))
    parser.add_argument('--username', default=os.environ.get('ABS_USER', ''))
    parser.add_argument('--password', default=os.environ.get('ABS_PASSWORD', ''))
    parser.add_argument('--insecure', action='store_true', help='skip TLS verification (self-signed)')
    parser.add_argument('--workers', type=int, default=4)
    parser.add_argument('--csv', default='remux_report.csv')
    parser.add_argument('--all', action='store_true', help='print every file, not just ones needing action')
    args = parser.parse_args()

    url = args.url
    if not url:
        try:
            url = input('Audiobookshelf URL: ').strip()
        except EOFError:
            url = ''
    if not url:
        print('error: --url (or ABS_URL) is required', file=sys.stderr)
        return 2
    token = args.token
    if not token:
        if args.username:
            pw = args.password or getpass.getpass('Audiobookshelf password: ')
            api = Abs(url, '', args.insecure)
            data = api.json('/login', method='POST', body={'username': args.username, 'password': pw})
            token = (data.get('user') or {}).get('accessToken') or data.get('accessToken') or \
                    (data.get('user') or {}).get('token') or data.get('token') or ''
            if not token:
                print('error: login returned no token', file=sys.stderr)
                return 1
        else:
            token = getpass.getpass('Audiobookshelf API token: ').strip()
    if not token:
        print('error: no token', file=sys.stderr)
        return 2

    api = Abs(url, token, args.insecure)
    try:
        libs_data = api.json('/api/libraries')
    except Exception as e:
        print(f'error: cannot list libraries: {e}', file=sys.stderr)
        return 1
    libs = [l for l in (libs_data.get('libraries') or []) if l.get('id')]
    if not libs:
        print('No libraries returned (check URL/token).', file=sys.stderr)
        return 1

    jobs: list[dict] = []
    book_count = 0
    for lib in libs:
        lib_id = lib['id']
        lib_name = lib.get('name') or lib_id
        page = 0
        total = None
        seen_books = 0
        while True:
            try:
                data = api.json(f'/api/libraries/{lib_id}/items', {
                    'limit': 100, 'page': page,
                    'sort': 'media.metadata.title', 'desc': 0,
                })
            except Exception as e:
                print(f'warning: {lib_name} page {page}: {e}', file=sys.stderr)
                break
            results = data.get('results') or []
            total = (data.get('total') if isinstance(data.get('total'), int) else total)
            if not results:
                break
            for item in results:
                if not isinstance(item, dict):
                    continue
                item_id = item.get('id') or ''
                title = ((item.get('media') or {}).get('metadata') or {}).get('title') or item.get('name') or item_id
                tracks = pick_tracks(item)
                if not tracks:
                    try:
                        item = api.json(f'/api/items/{item_id}')
                        tracks = pick_tracks(item)
                    except Exception:
                        tracks = []
                if not tracks:
                    continue
                book_count += 1
                seen_books += 1
                item_path = item.get('path') or ''
                for t in tracks:
                    content_url = t.get('contentUrl') or ''
                    if not content_url:
                        continue
                    file_url = content_url if content_url.startswith(('http://', 'https://')) \
                        else url.rstrip('/') + content_url
                    meta = t.get('metadata') if isinstance(t.get('metadata'), dict) else {}
                    filename = (meta.get('filename') or meta.get('name') or '') if meta else ''
                    if not filename:
                        # Sometimes the track metadata has just an extension.
                        base = urllib.parse.urlparse(content_url).path.rsplit('/', 1)[-1]
                        filename = base
                    jobs.append({
                        'library': lib_name,
                        'library_id': lib_id,
                        'item_id': item_id,
                        'book': title,
                        'track_index': t.get('index'),
                        'track_title': t.get('title') or '',
                        'filename': filename,
                        'item_path': item_path,
                        'content_url': content_url,
                        'file_url': file_url,
                        'mime': t.get('mimeType') or '',
                        'codec': t.get('codec') or '',
                        'size': t.get('size') or 0,
                        'duration': t.get('duration') or 0,
                        'server_file': (item_path.rstrip('/') + '/' + filename) if item_path and filename else '',
                    })
            page += 1
            if total is not None and page * 100 >= total:
                break
            if not results:
                break
            if page > 2000:
                break
        print(f'{lib_name}: {seen_books} books', file=sys.stderr)

    if not jobs:
        print('No audio tracks found in any library.')
        return 0

    print(f'\nChecking {len(jobs)} audio file(s) with {args.workers} worker(s)...', file=sys.stderr)
    results: list[dict] = []
    lock = threading.Lock()
    done = 0
    start = time.time()

    def work(job):
        nonlocal done
        r = analyze_file(api, job)
        with lock:
            done += 1
            if done % 25 == 0 or done == len(jobs):
                print(f'  {done}/{len(jobs)}', file=sys.stderr)
        return r

    if args.workers <= 1:
        results = [work(j) for j in jobs]
    else:
        with concurrent.futures.ThreadPoolExecutor(max_workers=args.workers) as ex:
            results = list(ex.map(work, jobs))

    # CSV report
    fields = ['library', 'book', 'track_index', 'track_title', 'filename', 'size',
              'mime', 'codec', 'detected_codec', 'container', 'layout', 'brand',
              'playable', 'progressive', 'remux_lossless', 'action', 'item_id',
              'content_url', 'server_file', 'error']
    try:
        with open(args.csv, 'w', newline='', encoding='utf-8') as f:
            writer = csv.DictWriter(f, fieldnames=fields, extrasaction='ignore')
            writer.writeheader()
            for r in results:
                writer.writerow(r)
    except Exception as e:
        print(f'warning: could not write {args.csv}: {e}', file=sys.stderr)

    # Summary
    counts: dict[str, int] = {}
    remux_needed = []
    not_lossless = []
    other = []
    for r in results:
        key = f"{r.get('container')}/{r.get('detected_codec')}"
        counts[key] = counts.get(key, 0) + 1
        if r.get('remux_lossless') == 'yes':
            remux_needed.append(r)
        elif r.get('remux_lossless') not in ('not needed',):
            not_lossless.append(r)
        if r.get('layout') == 'moov-last':
            pass

    print('\n=== SUMMARY ===')
    print(f'Libraries: {len(libs)}, books with audio: {book_count}, audio files: {len(results)}')
    print('Format breakdown:')
    for k in sorted(counts):
        print(f'  {counts[k]:4d}  {k}')
    print(f'Already Vita-progressive: {sum(1 for r in results if r.get("progressive") == "yes")}')
    print(f'Lossless remux makes progressive: {len(remux_needed)}')
    print(f'Needs transcode / not fixable by remux: {len(not_lossless)}')
    print(f'Report CSV: {os.path.abspath(args.csv)}')

    if remux_needed:
        print('\n--- Files needing lossless remux (moov at end, AAC/MP3-in-MP4) ---')
        for r in remux_needed:
            print(f"  {r['library']} / {r['book']} / {r['filename']}  [{r['container']}, {r['detected_codec']}, boxes: {r.get('boxes','')}]")
            if r.get('server_file'):
                print(f"      server path: {r['server_file']}")

    if not_lossless:
        print('\n--- Files that cannot be fixed by lossless remux alone ---')
        for r in not_lossless:
            print(f"  {r['library']} / {r['book']} / {r['filename']}  [{r['container']}, {r['detected_codec']}, layout: {r.get('layout','')}]  -> {r['action']}")

    if args.all:
        print('\n--- All files ---')
        for r in results:
            print(f"  {r['library']} / {r['book']} / {r['filename']}: container={r.get('container')} "
                  f"codec={r.get('detected_codec')} layout={r.get('layout','')} "
                  f"playable={r.get('playable')} progressive={r.get('progressive')} "
                  f"remux={r.get('remux_lossless')} | {r.get('action')}")
    return 0


if __name__ == '__main__':
    sys.exit(main())
