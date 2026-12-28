import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_vita/flutter_vita.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../models.dart';
import '../prefs.dart';
import '../theme.dart';
import '../vita_input.dart';
import '../ebook_parser.dart';
import '../remote_zip_reader.dart';
import '../screen_lock.dart';
import '../zip_reader.dart';

/// Offline ebook / comic reader.
///
/// Supports CBZ/ZIP image archives (manga/comics) and EPUB books (text).
/// Pages can be turned by swiping horizontally or vertically (toolbar
/// toggle), with an optional right-to-left manga direction. The last read
/// page and view mode are saved per item.
class EbookReaderScreen extends StatefulWidget {
  final AbsBook book;
  final String path;

  const EbookReaderScreen({super.key, required this.book, required this.path});

  @override
  State<EbookReaderScreen> createState() => _EbookReaderScreenState();
}

class _EbookReaderScreenState extends State<EbookReaderScreen> {
  ZipContent? _zip;
  bool _loading = true;
  String? _error;
  bool _comic = false;

  List<ZipEntry> _entries = const [];
  List<String> _textPages = const [];
  final Map<int, Uint8List> _pageCache = {};
  PageController _pageController = PageController();

  bool _horizontal = true;
  bool _rtl = false;
  int _page = 0;
  int _pageCount = 0;

  StreamSubscription<VitaNavEvent>? _padSub;
  late final PrefsStore _prefs;

  String _key(String suffix) => 'abs_vita.reader.${widget.book.id}.$suffix';

  @override
  void initState() {
    super.initState();
    final app = context.read<AbsAppState>();
    _prefs = app.prefs;
    _horizontal = _prefs.getString('abs_vita.reader.horizontal') != '0';
    _rtl = _prefs.getString(_key('rtl')) == '1';
    _padSub = VitaInput.events.listen(_onPad);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _padSub?.cancel();
    _zip?.close();
    _pageController.dispose();
    super.dispose();
  }

  void _onPad(VitaNavEvent e) {
    if (!mounted || !isCurrentVitaRoute(context)) return;
    if (context.read<AbsAppState>().screenLock.locked) return;
    final p = e.pressed;
    if (p & (VitaButtons.right | VitaButtons.r) != 0) {
      _step(1);
    } else if (p & (VitaButtons.left | VitaButtons.l) != 0) {
      _step(-1);
    } else if (p & VitaButtons.down != 0) {
      _step(1);
    } else if (p & VitaButtons.up != 0) {
      _step(-1);
    } else if (p & VitaButtons.triangle != 0) {
      _toggleAxis();
    } else if (p & VitaButtons.square != 0 && _comic) {
      _toggleRtl();
    }
  }

  void _showMessage(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _load() async {
    try {
      final app = context.read<AbsAppState>();
      final ZipContent zip;
      if (widget.path.isNotEmpty) {
        zip = ZipReader.open(widget.path);
      } else {
        if (!app.online) {
          throw const ZipFormatException(
              'This ebook is not saved offline and the server is unreachable');
        }
        zip = await RemoteZipReader.open(
            app.api, widget.book.id, widget.book.ebookIno);
      }
      _zip = zip;
      final fmt = widget.book.ebookFormat.toLowerCase();
      final ext = widget.path.contains('.')
          ? widget.path.split('.').last.toLowerCase()
          : '';
      final isComic =
          fmt == 'cbz' || fmt == 'zip' || ext == 'cbz' || ext == 'zip';
      final isEpub = fmt == 'epub' || ext == 'epub';
      if (isComic) {
        final images = comicPages(zip);
        if (images.isEmpty) {
          throw const ZipFormatException('No images found in this archive');
        }
        _comic = true;
        _entries = images;
        _pageCount = images.length;
      } else if (isEpub) {
        _comic = false;
        _textPages = await extractEpubPages(zip);
        _pageCount = _textPages.length;
        if (_pageCount == 0) {
          throw const ZipFormatException('No readable text found in this EPUB');
        }
      } else {
        throw ZipFormatException(
            'Unsupported ebook format: ${fmt.isEmpty ? ext : fmt}. Supported: CBZ and EPUB.');
      }
      final saved = int.tryParse(_prefs.getString(_key('page')) ?? '') ?? 0;
      _page = saved.clamp(0, _pageCount - 1);
      final old = _pageController;
      _pageController = PageController(initialPage: _page);
      if (mounted) {
        setState(() => _loading = false);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
      if (isComic) {
        _prefetch(_page + 1);
        _prefetch(_page - 1);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Could not open ebook: $e';
        });
      }
    }
  }

  void _savePref(String suffix, String value) {
    unawaited(_prefs.setString(_key(suffix), value));
  }

  void _onPageChanged(int index) {
    setState(() {
      _page = index;
      for (final k
          in _pageCache.keys.where((k) => (k - index).abs() > 1).toList()) {
        _pageCache.remove(k);
      }
    });
    _savePref('page', '$index');
    _prefetch(index + 1);
    _prefetch(index - 1);
  }

  void _prefetch(int index) {
    if (index < 0 || index >= _pageCount || _pageCache.containsKey(index)) {
      return;
    }
    final zip = _zip;
    if (zip == null || _entries.isEmpty) return;
    unawaited(zip.readEntryBytes(_entries[index]).then((bytes) {
      if (mounted) _pageCache[index] = bytes;
    }).catchError((_) {}));
  }

  void _step(int delta) {
    if (!_pageController.hasClients || _pageCount == 0) return;
    final next = (_page + delta).clamp(0, _pageCount - 1);
    if (next == _page) return;
    _pageController.animateToPage(
      next,
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
    );
  }

  void _toggleAxis() {
    if (_loading || _error != null) return;
    final old = _pageController;
    setState(() {
      _horizontal = !_horizontal;
      _pageController = PageController(initialPage: _page);
    });
    _prefs.setString('abs_vita.reader.horizontal', _horizontal ? '1' : '0');
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    _showMessage(_horizontal
        ? 'Horizontal view: landscape pages, swipe sideways'
        : 'Vertical view: upright pages, swipe up/down');
  }

  void _toggleRtl() {
    setState(() => _rtl = !_rtl);
    _savePref('rtl', _rtl ? '1' : '0');
    _showMessage(_rtl ? 'Right-to-left pages' : 'Left-to-right pages');
  }

  Widget _buildImagePage(int index) {
    final zip = _zip;
    if (zip == null || index < 0 || index >= _entries.length) {
      return const SizedBox.shrink();
    }
    return _ComicPage(
      key: ValueKey('comic-${widget.book.id}-$index-$_horizontal'),
      index: index,
      content: zip,
      entry: _entries[index],
      cache: _pageCache,
      horizontal: _horizontal,
    );
  }

  Widget _buildTextPage(int index) {
    final body = Container(
      color: const Color(0xFF10151C),
      alignment: Alignment.topLeft,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(28, 16, 28, 24),
        child: Text(
          _textPages[index],
          style: const TextStyle(
            fontSize: 17,
            height: 1.45,
            color: Color(0xFFF3F4F6),
          ),
        ),
      ),
    );
    if (!_horizontal) return body;
    // Horizontal view is a rotated landscape page: lay the text out in the
    // tall (portrait) box and rotate it 90° to fill the wide screen.
    return LayoutBuilder(
      builder: (context, constraints) => Center(
        child: RotatedBox(
          quarterTurns: 1,
          child: SizedBox(
            width: constraints.maxHeight,
            height: constraints.maxWidth,
            child: body,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AbsAppState>();
    final lock = app.screenLock;
    final subtitle = _loading
        ? 'Opening…'
        : _error != null
            ? 'Reader error'
            : 'Page ${_page + 1} / $_pageCount • '
                '${_horizontal ? "Horizontal" : "Vertical"} • '
                '${_comic ? (_rtl ? "RTL" : "LTR") : "Book"}';
    final content = Scaffold(
      backgroundColor: Colors.black,
      appBar: VitaHeader(
        title: widget.book.title,
        subtitle: subtitle,
        showBack: true,
        actions: [
          if (!_loading && _error == null) ...[
            TextButton.icon(
              onPressed: _toggleAxis,
              icon: Icon(
                _horizontal ? Icons.swap_horiz : Icons.swap_vert,
                size: 19,
              ),
              label: Text(_horizontal ? 'Horizontal' : 'Vertical'),
            ),
            if (_comic)
              TextButton(
                onPressed: _toggleRtl,
                child: Text(_rtl ? '← RTL' : 'LTR →'),
              ),
            IconButton(
              tooltip: 'Lock screen',
              icon: const Icon(Icons.lock_outline),
              onPressed: () => lock.lock(),
            ),
          ],
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 14, color: Color(0xFFFFB4AB)),
                    ),
                  ),
                )
              : PageView.builder(
                  key: ValueKey(_horizontal),
                  controller: _pageController,
                  scrollDirection:
                      _horizontal ? Axis.horizontal : Axis.vertical,
                  reverse: _horizontal && _rtl,
                  itemCount: _pageCount,
                  onPageChanged: _onPageChanged,
                  itemBuilder: (_, index) =>
                      _comic ? _buildImagePage(index) : _buildTextPage(index),
                ),
    );
    return Stack(
      children: [
        AbsorbPointer(absorbing: lock.locked, child: content),
        if (lock.locked)
          ScreenLockOverlay(
            title: widget.book.title,
            subtitle: _loading ? 'Opening…' : 'Page ${_page + 1} / $_pageCount',
          ),
      ],
    );
  }
}

class _ComicPage extends StatefulWidget {
  final int index;
  final ZipContent content;
  final ZipEntry entry;
  final Map<int, Uint8List> cache;
  final bool horizontal;

  const _ComicPage({
    super.key,
    required this.index,
    required this.content,
    required this.entry,
    required this.cache,
    required this.horizontal,
  });

  @override
  State<_ComicPage> createState() => _ComicPageState();
}

class _ComicPageState extends State<_ComicPage> {
  Uint8List? _bytes;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _ComicPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index ||
        oldWidget.content != widget.content ||
        oldWidget.horizontal != widget.horizontal) {
      _load();
    }
  }

  void _load() {
    final cached = widget.cache[widget.index];
    if (cached != null) {
      _bytes = cached;
      _error = null;
      return;
    }
    _bytes = null;
    _error = null;
    widget.content.readEntryBytes(widget.entry).then((bytes) {
      widget.cache[widget.index] = bytes;
      if (mounted) setState(() => _bytes = bytes);
    }).catchError((Object e) {
      if (mounted) setState(() => _error = e);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Center(
        child: Text('Could not read page: $_error',
            style: const TextStyle(color: Color(0xFFFFB4AB))),
      );
    }
    final bytes = _bytes;
    if (bytes == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(strokeWidth: 2),
            const SizedBox(height: 8),
            Text('Loading page ${widget.index + 1}…',
                style: const TextStyle(fontSize: 12, color: Color(0xFF8E9AAE))),
          ],
        ),
      );
    }
    // Downscale during decode to roughly screen size (rotated landscape pages
    // use height up to 800 px; upright pages up to 560 px). This is much
    // faster and uses far less RAM than decoding full-resolution manga scans.
    final image = Image.memory(
      bytes,
      fit: BoxFit.contain,
      gaplessPlayback: true,
      filterQuality: FilterQuality.low,
      cacheHeight: widget.horizontal ? 800 : 560,
      errorBuilder: (_, __, ___) => const SizedBox(
        width: 300,
        height: 100,
        child: Center(
          child: Text('Could not decode this image',
              style: TextStyle(color: Color(0xFF8E9AAE))),
        ),
      ),
    );
    if (widget.horizontal) {
      return ColoredBox(
        color: Colors.black,
        child: SizedBox.expand(
          child: FittedBox(
            fit: BoxFit.contain,
            child: RotatedBox(quarterTurns: 1, child: image),
          ),
        ),
      );
    }
    return Container(
      color: Colors.black,
      alignment: Alignment.center,
      child: image,
    );
  }
}
