import 'dart:io';

import 'package:flutter/material.dart';

/// Vita-specific styling. Kept deliberately flat: backdrop blurs and heavy
/// opacity layers cost 40+ ms of raster on the console's GPU path.
class VitaTheme {
  static ThemeData get dark => ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF0C0E12),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF6EE7B7),
          onPrimary: Color(0xFF042018),
          secondary: Color(0xFF93C5FD),
          surface: Color(0xFF171B22),
          onSurface: Color(0xFFF3F4F6),
          error: Color(0xFFFCA5A5),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF0C0E12),
          foregroundColor: Color(0xFFF3F4F6),
          elevation: 0,
          toolbarHeight: 52,
        ),
        cardTheme: CardThemeData(
          color: const Color(0xFF171B22),
          elevation: 0,
          margin: EdgeInsets.zero,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF6EE7B7),
            foregroundColor: const Color(0xFF042018),
            minimumSize: const Size(120, 44),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: const Color(0xFFF3F4F6),
            side: const BorderSide(color: Color(0xFF3A4354)),
            minimumSize: const Size(100, 44),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: const Color(0xFF171B22),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: Color(0xFF3A4354)),
          ),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        ),
        focusColor: const Color(0x556EE7B7),
        visualDensity: VisualDensity.compact,
      );
}

/// A thin, cheap progress bar (a single CustomPaint, no Text widgets).
class VitaBar extends StatelessWidget {
  final double value;
  final Color color;
  final double height;

  const VitaBar({
    super.key,
    required this.value,
    this.color = const Color(0xFF6EE7B7),
    this.height = 5,
  });

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(height / 2),
        child: Container(
          height: height,
          color: const Color(0xFF2B3240),
          child: Align(
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: value.clamp(0.0, 1.0),
              child: Container(color: color),
            ),
          ),
        ),
      );
}

/// Cover image loaded from the local cache file. No network decode on the UI
/// thread, and bounded image dimensions keep GPU memory small.
class CachedCover extends StatelessWidget {
  final String? path;
  final double width;
  final double height;
  final String? placeholderText;

  const CachedCover({
    super.key,
    required this.path,
    required this.width,
    required this.height,
    this.placeholderText = '',
  });

  @override
  Widget build(BuildContext context) {
    if (path != null) {
      final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
      final cacheWidth = width.isFinite ? (width * dpr).round() : null;
      return ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Image.file(
          File(path!),
          width: width,
          height: height,
          fit: BoxFit.cover,
          filterQuality: FilterQuality.low,
          cacheWidth: cacheWidth != null && cacheWidth > 0 ? cacheWidth : null,
          gaplessPlayback: true,
          errorBuilder: (_, __, ___) => _placeholder(),
        ),
      );
    }
    return _placeholder();
  }

  /// Deliberately a single Icon and no Text: while scrolling, many tiles are
  /// still waiting for their cover, and the Vita pays about a millisecond per
  /// Text widget to build.
  Widget _placeholder() => Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: const Color(0xFF222A36),
          borderRadius: BorderRadius.circular(6),
        ),
        alignment: Alignment.center,
        child: const Icon(Icons.menu_book, size: 26, color: Color(0xFF4B5567)),
      );
}

/// Consistent top bar with an optional Back button.
class VitaHeader extends StatelessWidget implements PreferredSizeWidget {
  final String title;
  final String? subtitle;
  final bool showBack;
  final List<Widget> actions;

  const VitaHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.showBack = false,
    this.actions = const [],
  });

  @override
  Size get preferredSize => const Size.fromHeight(52);

  @override
  Widget build(BuildContext context) => AppBar(
        automaticallyImplyLeading: false,
        leading: showBack
            ? IconButton(
                tooltip: 'Back (○)',
                icon: const Icon(Icons.arrow_back),
                onPressed: () => Navigator.of(context).maybePop(),
              )
            : const Icon(Icons.headphones, color: Color(0xFF6EE7B7)),
        title: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            if (subtitle != null)
              Text(
                subtitle!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11, color: Color(0xFF8E9AAE)),
              ),
          ],
        ),
        actions: actions,
      );
}
