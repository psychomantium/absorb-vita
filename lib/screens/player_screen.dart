import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_vita/flutter_vita.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../models.dart';
import '../player.dart';
import '../screen_lock.dart';
import '../theme.dart';
import '../vita_input.dart';

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key});

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  String? _cover;
  String? _lastItemId;
  StreamSubscription<VitaNavEvent>? _padSub;

  @override
  void initState() {
    super.initState();
    _padSub = VitaInput.events.listen(_onPad);
  }

  @override
  void dispose() {
    _padSub?.cancel();
    super.dispose();
  }

  void _onPad(VitaNavEvent e) {
    if (!mounted || !isCurrentVitaRoute(context)) return;
    final app = context.read<AbsAppState>();
    final player = app.player;
    final book = player.book;
    if (book == null) return;
    if (app.screenLock.locked) return;
    final p = e.pressed;
    if (p & VitaButtons.start != 0) {
      if (!player.loading) player.playPause();
    } else if (p & VitaButtons.l != 0) {
      player.seekBy(-30);
    } else if (p & VitaButtons.r != 0) {
      player.seekBy(30);
    } else if (p & VitaButtons.triangle != 0) {
      player.skipChapter(-1);
    } else if (p & VitaButtons.square != 0) {
      player.skipChapter(1);
    } else if (p & VitaButtons.select != 0) {
      if (book.chapters.isNotEmpty) {
        _showChapters(context, book, player);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AbsAppState>();
    final player = app.player;
    final book = player.book;

    if (book == null) {
      return Scaffold(
        appBar: const VitaHeader(title: 'Player', showBack: true),
        body: const Center(child: Text('Nothing is loaded')),
      );
    }
    if (_lastItemId != book.id) {
      _lastItemId = book.id;
      _cover = app.downloads.coverPathSync(book);
      if (_cover == null) {
        app.downloads.coverPath(book).then((p) {
          if (mounted && p != null) setState(() => _cover = p);
        });
      }
    }

    final sec = player.bookSeconds;
    final dur = player.bookDuration;
    final fraction = dur > 0 ? (sec / dur).clamp(0.0, 1.0) : 0.0;

    final content = Scaffold(
      appBar: VitaHeader(
        title: book.title,
        subtitle: player.currentChapterTitle,
        showBack: true,
        actions: [
          IconButton(
            tooltip: 'Lock screen',
            icon: const Icon(Icons.lock_outline),
            onPressed: () => app.screenLock.lock(),
          ),
          IconButton(
            tooltip: 'Sync progress now',
            icon: const Icon(Icons.sync),
            onPressed: () async {
              await player.syncNow();
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                      content: Text('Progress synced'),
                      duration: Duration(seconds: 2)),
                );
              }
            },
          ),
        ],
      ),
      body: AnimatedBuilder(
        animation: player,
        builder: (_, __) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              CachedCover(path: _cover, width: 168, height: 168),
              const SizedBox(height: 10),
              Text(
                book.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style:
                    const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
              Text(
                player.currentChapterTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: Color(0xFF93C5FD)),
              ),
              if (player.error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    player.error!,
                    style:
                        const TextStyle(fontSize: 12, color: Color(0xFFFFB4AB)),
                  ),
                ),
              if (player.buffering != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    player.buffering!,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    style:
                        const TextStyle(fontSize: 12, color: Color(0xFF93C5FD)),
                  ),
                ),
              if (player.sleepLabel != null)
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.bedtime,
                          size: 13, color: Color(0xFF8E9AAE)),
                      const SizedBox(width: 4),
                      Text(
                        player.sleepLabel!,
                        style: const TextStyle(
                            fontSize: 11, color: Color(0xFF8E9AAE)),
                      ),
                    ],
                  ),
                ),
              const Spacer(),
              _SeekBar(
                value: fraction,
                onSeek: (f) {
                  if (dur > 0) player.seekBook(f * dur);
                },
              ),
              const SizedBox(height: 2),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(formatSeconds(sec),
                      style: const TextStyle(
                          fontSize: 12, color: Color(0xFFB6C2D4))),
                  Text('${(fraction * 100).toStringAsFixed(0)}%',
                      style: const TextStyle(
                          fontSize: 12, color: Color(0xFF8E9AAE))),
                  Text(formatSeconds(dur),
                      style: const TextStyle(
                          fontSize: 12, color: Color(0xFFB6C2D4))),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _Control(
                    icon: Icons.replay_30,
                    label: '-30s',
                    onPressed: () => player.seekBy(-30),
                  ),
                  const SizedBox(width: 20),
                  SizedBox(
                    width: 72,
                    height: 72,
                    child: FilledButton(
                      onPressed: player.loading ? null : player.playPause,
                      style: FilledButton.styleFrom(
                        shape: const CircleBorder(),
                        padding: EdgeInsets.zero,
                      ),
                      child: player.loading
                          ? const SizedBox(
                              width: 26,
                              height: 26,
                              child:
                                  CircularProgressIndicator(strokeWidth: 2.5),
                            )
                          : Icon(
                              player.playing ? Icons.pause : Icons.play_arrow,
                              size: 34),
                    ),
                  ),
                  const SizedBox(width: 20),
                  _Control(
                    icon: Icons.forward_30,
                    label: '+30s',
                    onPressed: () => player.seekBy(30),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 6,
                runSpacing: 6,
                children: [
                  OutlinedButton.icon(
                    onPressed: book.chapters.isEmpty
                        ? null
                        : () => _showChapters(context, book, player),
                    icon: const Icon(Icons.list, size: 18),
                    label: const Text('Chapters'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _showBookmarks(context, app, book, player),
                    icon: const Icon(Icons.bookmark_border, size: 18),
                    label: const Text('Bookmarks'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _showSleepSheet(context, player),
                    icon: const Icon(Icons.bedtime_outlined, size: 18),
                    label: Text(player.sleepActive ? 'Sleep •' : 'Sleep'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () {
                      player.stop();
                      Navigator.of(context).maybePop();
                    },
                    icon: const Icon(Icons.stop, size: 18),
                    label: const Text('Stop'),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                'START play/pause • L/R ±30s • △/□ chapter • SELECT chapters',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 10, color: Color(0xFF8E9AAE)),
              ),
            ],
          ),
        ),
      ),
    );
    return Stack(
      children: [
        AbsorbPointer(absorbing: app.screenLock.locked, child: content),
        if (app.screenLock.locked)
          ScreenLockOverlay(
            title: book.title,
            subtitle: player.currentChapterTitle,
          ),
      ],
    );
  }

  void _showChapters(BuildContext context, AbsBook book, VitaPlayer player) {
    final current = player.currentChapterIndex;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF171B22),
      builder: (ctx) => Column(
        children: [
          const VitaHeader(title: 'Chapters', showBack: true),
          Expanded(
            child: ListView.builder(
              itemCount: book.chapters.length,
              itemBuilder: (_, i) {
                final ch = book.chapters[i];
                final length = ch.end > ch.start ? ch.end - ch.start : 0.0;
                return ListTile(
                  dense: true,
                  leading: Icon(
                    i == current ? Icons.volume_up : Icons.circle_outlined,
                    size: 18,
                    color: i == current
                        ? const Color(0xFF6EE7B7)
                        : const Color(0xFF4B5567),
                  ),
                  title: Text(
                    ch.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight:
                          i == current ? FontWeight.w700 : FontWeight.w400,
                      color: i == current
                          ? const Color(0xFF6EE7B7)
                          : const Color(0xFFF3F4F6),
                    ),
                  ),
                  subtitle: Text(
                    length > 0
                        ? '${formatSeconds(ch.start)} • ${formatSeconds(length)}'
                        : formatSeconds(ch.start),
                    style: const TextStyle(fontSize: 11),
                  ),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    player.jumpToChapter(i);
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  void _showBookmarks(
    BuildContext context,
    AbsAppState app,
    AbsBook book,
    VitaPlayer player,
  ) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF171B22),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final marks = app.bookmarks.forBook(book.id);
          return Column(
            children: [
              const VitaHeader(title: 'Bookmarks', showBack: true),
              ListTile(
                dense: true,
                leading: const Icon(Icons.add_circle_outline,
                    color: Color(0xFF6EE7B7)),
                title: Text(
                  'Add bookmark at ${formatSeconds(player.bookSeconds)}',
                  style: const TextStyle(fontSize: 13),
                ),
                subtitle: Text(
                  player.currentChapterTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11),
                ),
                onTap: () async {
                  await app.bookmarks.add(
                    book.id,
                    player.bookSeconds,
                    player.currentChapterTitle,
                  );
                  setSheetState(() {});
                },
              ),
              const Divider(height: 1, color: Color(0xFF2B3240)),
              Expanded(
                child: marks.isEmpty
                    ? const Center(
                        child: Text('No bookmarks in this book yet',
                            style: TextStyle(
                                fontSize: 13, color: Color(0xFF8E9AAE))),
                      )
                    : ListView.builder(
                        itemCount: marks.length,
                        itemBuilder: (_, i) {
                          final m = marks[i];
                          return ListTile(
                            dense: true,
                            leading: const Icon(Icons.bookmark,
                                size: 18, color: Color(0xFF93C5FD)),
                            title: Text(
                              formatSeconds(m.time),
                              style: const TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w600),
                            ),
                            subtitle: Text(
                              m.chapter,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 11),
                            ),
                            trailing: IconButton(
                              tooltip: 'Delete bookmark',
                              icon: const Icon(Icons.delete_outline, size: 18),
                              onPressed: () async {
                                await app.bookmarks
                                    .remove(book.id, m.createdAt);
                                setSheetState(() {});
                              },
                            ),
                            onTap: () {
                              Navigator.of(ctx).pop();
                              player.seekBook(m.time);
                            },
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showSleepSheet(BuildContext context, VitaPlayer player) {
    final options = <int>[5, 15, 30, 45, 60];
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF171B22),
      builder: (ctx) => SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const VitaHeader(title: 'Sleep timer', showBack: true),
            ListTile(
              dense: true,
              leading: Icon(
                !player.sleepActive
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                color: !player.sleepActive
                    ? const Color(0xFF6EE7B7)
                    : const Color(0xFF8E9AAE),
              ),
              title: const Text('Off', style: TextStyle(fontSize: 14)),
              onTap: () {
                player.clearSleepTimer();
                Navigator.of(ctx).pop();
              },
            ),
            for (final minutes in options)
              ListTile(
                dense: true,
                leading: Icon(
                  (player.sleepLabel ?? '').startsWith('Sleep in') &&
                          player.sleepRemainingMinutes == minutes
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  color: player.sleepRemainingMinutes == minutes
                      ? const Color(0xFF6EE7B7)
                      : const Color(0xFF8E9AAE),
                ),
                title: Text('$minutes minutes',
                    style: const TextStyle(fontSize: 14)),
                onTap: () {
                  player.setSleepTimer(Duration(minutes: minutes));
                  Navigator.of(ctx).pop();
                },
              ),
            ListTile(
              dense: true,
              leading: Icon(
                player.sleepAtChapterEnd
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                color: player.sleepAtChapterEnd
                    ? const Color(0xFF6EE7B7)
                    : const Color(0xFF8E9AAE),
              ),
              title:
                  const Text('End of chapter', style: TextStyle(fontSize: 14)),
              subtitle: const Text('Pauses when the current chapter finishes',
                  style: TextStyle(fontSize: 11)),
              onTap: () {
                player.setSleepAtChapterEnd();
                Navigator.of(ctx).pop();
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Touch seek bar: tap anywhere to jump or drag the thumb. Keeps a local
/// preview fraction while dragging so the progress bar does not fight the
/// periodic position poll.
class _SeekBar extends StatefulWidget {
  final double value;
  final ValueChanged<double> onSeek;

  const _SeekBar({required this.value, required this.onSeek});

  @override
  State<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<_SeekBar> {
  double? _drag;

  double _fraction(double dx, double width) =>
      width <= 0 ? 0 : (dx / width).clamp(0.0, 1.0);

  @override
  Widget build(BuildContext context) {
    final frac = (_drag ?? widget.value).clamp(0.0, 1.0);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) => widget.onSeek(_fraction(d.localPosition.dx, width)),
          onHorizontalDragStart: (d) =>
              setState(() => _drag = _fraction(d.localPosition.dx, width)),
          onHorizontalDragUpdate: (d) =>
              setState(() => _drag = _fraction(d.localPosition.dx, width)),
          onHorizontalDragEnd: (_) {
            final f = _drag;
            setState(() => _drag = null);
            if (f != null) widget.onSeek(f);
          },
          onHorizontalDragCancel: () => setState(() => _drag = null),
          child: SizedBox(
            height: 28,
            child: Center(
              child: Container(
                height: 10,
                decoration: BoxDecoration(
                  color: const Color(0xFF2B3240),
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: frac,
                    child: Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF6EE7B7),
                        borderRadius: BorderRadius.circular(5),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Control extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  const _Control(
      {required this.icon, required this.label, required this.onPressed});

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            onPressed: onPressed,
            icon: Icon(icon, size: 30),
            color: const Color(0xFFD1D9E6),
          ),
          Text(label,
              style: const TextStyle(fontSize: 11, color: Color(0xFF8E9AAE))),
        ],
      );
}
