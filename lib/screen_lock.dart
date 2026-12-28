import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_vita/flutter_vita.dart';

import 'vita_input.dart';

/// Screen lock for the Player and Reader screens.
///
/// While locked:
///  - front touch is blocked by the overlay in those screens,
///  - Flutter pad focus is disabled (PadMode.none), so D-pad / ✕ / ○ cannot
///    activate controls or pop routes,
///  - the app's own pad listeners ignore shortcuts.
///
/// Unlocking requires holding SELECT for about 1.2 seconds (not a single
/// accidental tap). Rear touch scrolling is disabled globally in main.dart.
class ScreenLockController extends ChangeNotifier {
  static const Duration holdToUnlock = Duration(milliseconds: 1200);

  bool locked = false;
  StreamSubscription<VitaNavEvent>? _sub;
  Timer? _holdTimer;

  Future<void> lock() async {
    if (locked) return;
    locked = true;
    FocusManager.instance.primaryFocus?.unfocus();
    _listenForUnlock();
    notifyListeners();
    try {
      await FlutterVita.configure(pad: PadMode.none);
    } catch (_) {}
  }

  Future<void> unlock() async {
    if (!locked) return;
    locked = false;
    _holdTimer?.cancel();
    _holdTimer = null;
    _sub?.cancel();
    _sub = null;
    FocusManager.instance.primaryFocus?.unfocus();
    notifyListeners();
    try {
      await FlutterVita.configure(pad: PadMode.focus);
    } catch (_) {}
  }

  void _listenForUnlock() {
    _sub ??= VitaInput.events.listen((e) {
      if (!locked) return;
      if (e.pressed & VitaButtons.select == 0) return;
      _holdTimer?.cancel();
      _holdTimer = Timer(holdToUnlock, () async {
        if (!locked) return;
        try {
          final state = await VitaPad.read();
          if (locked && state.pressed(VitaButtons.select)) {
            await unlock();
          }
        } catch (_) {}
      });
    });
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    _sub?.cancel();
    super.dispose();
  }
}

/// Full-screen blocker + message shown while [ScreenLockController.locked].
class ScreenLockOverlay extends StatelessWidget {
  final String title;
  final String? subtitle;

  const ScreenLockOverlay({super.key, required this.title, this.subtitle});

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: AbsorbPointer(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {},
          child: ColoredBox(
            color: const Color(0xE60C0E12),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.lock, size: 44, color: Color(0xFF6EE7B7)),
                    const SizedBox(height: 12),
                    const Text(
                      'Screen locked',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFF3F4F6),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 14,
                        color: Color(0xFF93C5FD),
                      ),
                    ),
                    if (subtitle != null && subtitle!.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        subtitle!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF8E9AAE),
                        ),
                      ),
                    ],
                    const SizedBox(height: 18),
                    const Text(
                      'Touch and buttons are disabled.\nHold SELECT for ~1 second to unlock.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.4,
                        color: Color(0xFFB6C2D4),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
