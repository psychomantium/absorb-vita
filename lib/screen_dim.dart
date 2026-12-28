import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_vita/flutter_vita.dart';
import 'package:screen_vita/screen_vita.dart';

import 'prefs.dart';
import 'vita_input.dart';

/// Automatic screen dim on inactivity, to save battery while listening.
///
/// Dimming sets the display to its lowest allowed brightness (21) through
/// SceAVConfig and, while dimmed, parks the controller focus (PadMode.none) and
/// mutes screen shortcuts so the first button press only wakes the screen. The
/// user's registry brightness value is restored on wake; the system brightness
/// preference is never modified.
class ScreenDimController extends ChangeNotifier {
  static const _key = 'abs_vita.autodim_seconds';
  static const int dimBrightness = 21;

  static const Map<int, String> options = {
    0: 'Off',
    30: '30 s',
    60: '1 min',
    120: '2 min',
    300: '5 min',
  };

  final PrefsStore prefs;
  final bool Function()? canFocus;
  int autoDimSeconds = 60;
  bool dimmed = false;

  bool _available = false;
  int _baseline = 65536;
  Timer? _timer;
  bool _started = false;

  ScreenDimController(this.prefs, {this.canFocus}) {
    final saved = int.tryParse(prefs.getString(_key) ?? '');
    if (saved != null && (saved == 0 || options.containsKey(saved))) {
      autoDimSeconds = saved;
    }
  }

  bool get available => _available;

  Future<void> start() async {
    if (_started) return;
    _started = true;
    VitaInput.onAnyInput = activity;
    final state = await ScreenVita.state();
    if (state != null) {
      _available = true;
      _baseline = state.current.clamp(21, state.max);
    }
    _schedule();
    notifyListeners();
  }

  void _schedule() {
    _timer?.cancel();
    _timer = null;
    if (!_available || dimmed || autoDimSeconds <= 0) return;
    _timer = Timer(Duration(seconds: autoDimSeconds), _dim);
  }

  /// Any touch or button resets the idle timer, or wakes a dimmed screen.
  void activity() {
    if (dimmed) {
      _wake();
    } else {
      _schedule();
    }
  }

  Future<void> _dim() async {
    if (dimmed || !_available) return;
    dimmed = true;
    VitaInput.muted = true;
    VitaInput.onPressWhileMuted = _wake;
    notifyListeners();
    await ScreenVita.setBrightness(dimBrightness);
    try {
      await FlutterVita.configure(pad: PadMode.none);
    } catch (_) {}
  }

  Future<void> _wake() async {
    if (!dimmed) return;
    dimmed = false;
    VitaInput.muted = false;
    VitaInput.onPressWhileMuted = null;
    notifyListeners();
    await ScreenVita.setBrightness(_baseline);
    if (canFocus?.call() ?? true) {
      try {
        await FlutterVita.configure(pad: PadMode.focus);
      } catch (_) {}
    }
    _schedule();
  }

  Future<void> setAutoDimSeconds(int seconds) async {
    if (seconds != 0 && !options.containsKey(seconds)) return;
    autoDimSeconds = seconds;
    await prefs.setString(_key, '$seconds');
    if (dimmed) {
      await _wake();
    } else {
      _schedule();
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    VitaInput.muted = false;
    VitaInput.onPressWhileMuted = null;
    if (dimmed && _available) {
      unawaited(ScreenVita.setBrightness(_baseline));
    }
    super.dispose();
  }
}
