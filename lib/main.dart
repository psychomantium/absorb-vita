import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_vita/flutter_vita.dart';
import 'package:provider/provider.dart';

import 'app_state.dart';
import 'boot_log.dart';
import 'screens/boot_screen.dart';
import 'screens/library_screen.dart';
import 'screens/sign_in_screen.dart';
import 'theme.dart';

/// The first frame is presented before anything else happens: no plugin call,
/// no file access and no network request runs before `runApp`, so a console
/// that cannot finish start-up still shows the boot screen and says why.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Written before the first frame: if the engine never presents one, the
  // presence of this file is the proof that Dart itself started.
  try {
    final temp = Directory.systemTemp.path; // ux0:data/<TITLEID>/tmp
    final slash = temp.lastIndexOf('/');
    BootLog.attach(slash > 0 ? temp.substring(0, slash) : 'ux0:data/ABSOR0001');
  } catch (_) {}
  BootLog.write('main: dart started (vita: ${FlutterVita.isPSVita})');
  FlutterError.onError = (details) {
    BootLog.error('FlutterError', details.exception, details.stack);
    FlutterError.presentError(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    BootLog.error('PlatformError', error, stack);
    return true;
  };
  runApp(const AbsVitaApp());
}

class AbsVitaApp extends StatefulWidget {
  const AbsVitaApp({super.key});

  @override
  State<AbsVitaApp> createState() => _AbsVitaAppState();
}

class _AbsVitaAppState extends State<AbsVitaApp> with WidgetsBindingObserver {
  AbsAppState? _app;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // After the first frame, so start-up I/O can never delay it.
    WidgetsBinding.instance.addPostFrameCallback((_) => _boot());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final app = _app;
      if (app != null && app.api.isSignedIn) {
        unawaited(app.refreshProgress());
      }
    }
  }

  Future<void> _boot() async {
    BootLog.write('boot: first frame presented');

    // Console settings first: pad focus is what makes the UI usable, and it
    // is Dart-only, so it costs nothing if the channel is missing.
    try {
      await FlutterVita.configure(pad: PadMode.focus)
          .timeout(const Duration(seconds: 3));
      BootLog.write('configure: pad focus');
    } catch (e) {
      BootLog.error('configure', e);
    }

    final app = AbsAppState();
    await app.init();
    if (!mounted) return;

    if (app.fatalError != null) {
      setState(() => _failed = true);
      return;
    }
    setState(() => _app = app);

    // The rest of the console settings, now that the UI is live. The watchdog
    // stays off: a silent UI thread relaunches the app after 30 s, which turns
    // a slow start into an endless splash.
    try {
      await FlutterVita.configure(
        keepAwake: true,
        // Rear touch scrolling caused accidental input while reading/listening;
        // keep the rear panel disabled.
        rearTouch: RearTouch.none,
        cpuClock: CpuClock.high,
        onExit: ExitBehaviour.auto,
        psButton: PsButton.system,
        debugStrip: DebugStrip.hidden,
      ).timeout(const Duration(seconds: 3));
      BootLog.write('configure: console settings applied');
    } catch (e) {
      BootLog.error('configure (extras)', e);
    }

    if (app.api.isSignedIn) {
      // Not awaited: the library screen appears immediately and shows
      // "Connecting…" until the server answers.
      unawaited(app.restoreSession());
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = _app;
    if (app == null) {
      return MaterialApp(
        title: 'Absorb Vita',
        debugShowCheckedModeBanner: false,
        theme: VitaTheme.dark,
        home: BootScreen(failed: _failed),
      );
    }
    return ChangeNotifierProvider<AbsAppState>.value(
      value: app,
      child: AnimatedBuilder(
        animation: app.screenDim,
        builder: (context, _) {
          final signedIn = context.watch<AbsAppState>().api.isSignedIn;
          final dimmed = app.screenDim.dimmed;
          return MaterialApp(
            title: 'Absorb Vita',
            debugShowCheckedModeBanner: false,
            theme: VitaTheme.dark,
            builder: (context, child) {
              final content = child ?? const SizedBox.shrink();
              if (dimmed) {
                // While dimmed, absorb the first touch: it only wakes the
                // screen instead of pressing whatever is underneath.
                return Stack(
                  children: [
                    content,
                    Positioned.fill(
                      child: Listener(
                        behavior: HitTestBehavior.opaque,
                        onPointerDown: (_) => app.screenDim.activity(),
                      ),
                    ),
                  ],
                );
              }
              return Listener(
                behavior: HitTestBehavior.translucent,
                onPointerDown: (_) => app.screenDim.activity(),
                child: content,
              );
            },
            home: signedIn ? const LibraryScreen() : const SignInScreen(),
          );
        },
      ),
    );
  }
}
