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
  ZipReader? _zip;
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
      final zip = ZipReader.open(widget.path);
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
        _textPages = extractEpubPages(zip);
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
    _showMessage(_horizontal ? 'Horizontal swipe' : 'Vertical swipe');
  }

  void _toggleRtl() {
    setState(() => _rtl = !_rtl);
    _savePref('rtl', _rtl ? '1' : '0');
    _showMessage(_rtl ? 'Right-to-left pages' : 'Left-to-right pages');
  }

  Uint8List _pageBytes(int index) {
    final cached = _pageCache[index];
    if (cached != null) return cached;
    final bytes = _zip!.readEntry(_entries[index]);
    _pageCache[index] = bytes;
    // Keep memory bounded: only the current page and its immediate neighbours.
    for (final k
        in _pageCache.keys.where((k) => (k - _page).abs() > 1).toList()) {
      _pageCache.remove(k);
    }
    return bytes;
  }

  Widget _buildImagePage(int index) {
    try {
      final bytes = _pageBytes(index);
      return Container(
        color: Colors.black,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(4),
        child: Image.memory(
          bytes,
          fit: BoxFit.contain,
          gaplessPlayback: true,
          filterQuality: FilterQuality.low,
          cacheWidth: 1200,
          errorBuilder: (_, __, ___) => const Center(
            child: Text('Could not decode this image',
                style: TextStyle(color: Color(0xFF8E9AAE))),
          ),
        ),
      );
    } catch (e) {
      return Center(
        child: Text('Could not read page: $e',
            style: const TextStyle(color: Color(0xFFFFB4AB))),
      );
    }
  }

  Widget _buildTextPage(int index) {
    return Container(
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
  }

  @override
  Widget build(BuildContext context) {
    final subtitle = _loading
        ? 'Opening…'
        : _error != null
            ? 'Reader error'
            : 'Page ${_page + 1} / $_pageCount • '
                '${_horizontal ? "Horizontal" : "Vertical"} • '
                '${_comic ? (_rtl ? "RTL" : "LTR") : "Book"}';
    return Scaffold(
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
                child: Text(_rtl ? 'RTL' : 'LTR'),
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
  }
}
