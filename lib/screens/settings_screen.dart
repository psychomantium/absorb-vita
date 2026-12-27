import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../player.dart';
import '../screen_dim.dart';
import '../theme.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AbsAppState>();
    final caExists = File(app.downloads.caPath).existsSync();
    final pending = app.pending.load().length;

    return Scaffold(
      appBar: const VitaHeader(title: 'Settings', showBack: true),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Server', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  Text(app.api.baseUrl, style: const TextStyle(fontSize: 13, color: Color(0xFF93C5FD))),
                  Text(
                    app.online ? 'Connected' : 'Offline',
                    style: TextStyle(
                      fontSize: 12,
                      color: app.online ? const Color(0xFF6EE7B7) : const Color(0xFFFCA5A5),
                    ),
                  ),
                  if (app.api.username != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text('User: ${app.api.username}',
                          style: const TextStyle(fontSize: 12, color: Color(0xFF8E9AAE))),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Storage & sync', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  Text('Downloads: ${formatBytes(app.downloads.totalDownloadedBytes)} '
                      '(${app.downloads.entries.where((e) => e.completed).length} files)'),
                  Text('Data folder: ${app.downloads.dataRoot}'),
                  Text('Pending progress sync: $pending'),
                  Text('Custom CA certificate: ${caExists ? "installed" : "none"} '
                      '(${app.downloads.caPath})'),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 10,
                    children: [
                      FilledButton.icon(
                        onPressed: app.busy
                            ? null
                            : () async {
                                await app.pending.flush(app.api);
                                await app.loadLibraries();
                              },
                        icon: const Icon(Icons.sync),
                        label: const Text('Sync & refresh'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () async {
                          await app.api.setCustomCa(
                              caExists ? null : app.downloads.caPath);
                          app.downloads.resetImageClient();
                          app.downloads.retryFailedImages();
                        },
                        icon: const Icon(Icons.verified_user),
                        label: Text(caExists ? 'Disable custom CA' : 'Enable custom CA'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: AnimatedBuilder(
              animation: app.screenDim,
              builder: (_, __) => Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Screen & battery',
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    const Text('Auto-dim screen after inactivity',
                        style: TextStyle(fontSize: 12, color: Color(0xFFB6C2D4))),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final e in ScreenDimController.options.entries)
                          ChoiceChip(
                            visualDensity: VisualDensity.compact,
                            label: Text(e.value, style: const TextStyle(fontSize: 12)),
                            selected: app.screenDim.autoDimSeconds == e.key,
                            onSelected: (_) => app.screenDim.setAutoDimSeconds(e.key),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      app.screenDim.available
                          ? 'Idle drops the backlight to its lowest level; any button or touch wakes it. '
                              'Playback and downloads keep running while dimmed.'
                          : 'Brightness control is unavailable on this build.',
                      style: const TextStyle(fontSize: 11, color: Color(0xFF8E9AAE)),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('About Absorb Vita', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  const Text(
                    'An Audiobookshelf client built for the PS Vita using flutter-vita.\n\n'
                    'Downloads stream directly to ux0: and resume after interruption. '
                    'Playback supports MP3, M4A/AAC, WAV and FLAC audio; OGG Vorbis and '
                    'Opus are not supported yet. Playback speed is fixed at 1.0.',
                    style: TextStyle(fontSize: 12, height: 1.4, color: Color(0xFFB6C2D4)),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Buttons: D-pad / left stick moves focus, ✕ activates, ○ goes back.\n'
                    'Library: L/R switch library, △ sort, □ refresh, SELECT downloads, START player.\n'
                    'Book: START plays/streams, □ downloads or pauses/resumes.\n'
                    'Player: START play/pause, L/R ±30s, △/□ previous/next chapter, SELECT chapters.',
                    style: TextStyle(fontSize: 12, color: Color(0xFF8E9AAE)),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Center(
            child: OutlinedButton.icon(
              onPressed: () async {
                await app.signOut();
                if (context.mounted) Navigator.of(context).popUntil((r) => r.isFirst);
              },
              icon: const Icon(Icons.logout),
              label: const Text('Sign out'),
            ),
          ),
        ],
      ),
    );
  }
}
