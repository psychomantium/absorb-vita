import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_vita/flutter_vita.dart';

/// One shared controller-event stream for the whole app.
///
/// `VitaPad.nav()` parks a native thread per listener, and `PadMode.focus`
/// already runs one for D-pad/stick movement and ✕/○. Screens should share
/// this broadcast stream instead of each opening their own `nav()` loop.
class VitaInput {
  static StreamSubscription<VitaNavEvent>? _sub;
  static final StreamController<VitaNavEvent> _controller =
      StreamController<VitaNavEvent>.broadcast();

  /// Called for every button/stick event, before screens see it. The
  /// auto-dim controller uses this as user activity.
  static void Function()? onAnyInput;

  /// While [muted] (the screen is dimmed), events wake the screen through
  /// [onPressWhileMuted] instead of reaching focus or screen shortcuts.
  static bool muted = false;
  static void Function()? onPressWhileMuted;

  static Stream<VitaNavEvent> get events {
    _sub ??= VitaPad.nav().listen(
      (event) {
        if (muted) {
          onPressWhileMuted?.call();
          return;
        }
        onAnyInput?.call();
        _controller.add(event);
      },
      onError: (Object _) {},
    );
    return _controller.stream;
  }
}

/// True when [context] sits on the top route (so a screen underneath a pushed
/// player or dialog does not react to the same button press).
bool isCurrentVitaRoute(BuildContext context) {
  final route = ModalRoute.of(context);
  return route == null || route.isCurrent;
}
