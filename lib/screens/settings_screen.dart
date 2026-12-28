import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../download_manager.dart';
import '../player.dart';
import '../screen_dim.dart';
import '../theme.dart';
import '../version.dart';
import 'update_dialog.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AbsAppState>();
    final caExists = File(app.downloads.caPath).existsSync();
    final pending = app.pending.load().length;

    return Scaffold(
      appBar: const VitaHeader(title: 'Settings', showBack: true),
      body: AnimatedBuilder(
        animation: app.downloads,
        builder: (context, _) => ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Server',
                        style: TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    Text(app.api.baseUrl,
                        style: const TextStyle(
                            fontSize: 13, color: Color(0xFF93C5FD))),
                    Text(
                      app.online ? 'Connected' : 'Offline',
                      style: TextStyle(
                        fontSize: 12,
                        color: app.online
                            ? const Color(0xFF6EE7B7)
                            : const Color(0xFFFCA5A5),
                      ),
                    ),
                    if (app.api.username != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text('User: ${app.api.username}',
                            style: const TextStyle(
                                fontSize: 12, color: Color(0xFF8E9AAE))),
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
                    Row(
                      children: [
                        const Text('Updates',
                            style: TextStyle(
                                fontSize: 15, fontWeight: FontWeight.w700)),
                        const Spacer(),
                        Text('v$kAbsorbVitaVersion',
                            style: const TextStyle(
                                fontSize: 13, color: Color(0xFF93C5FD))),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Check for updates automatically on launch',
                            style: TextStyle(
                                fontSize: 12, color: Color(0xFFB6C2D4)),
                          ),
                        ),
                        Switch(
                          value: app.updates.autoCheckEnabled,
                          onChanged: (v) => app.updates.setAutoCheck(v),
                        ),
                      ],
                    ),
                    if (app.updates.message != null)
                      Text(
                        app.updates.message!,
                        style: const TextStyle(
                            fontSize: 11, color: Color(0xFF93C5FD)),
                      ),
                    if (app.updates.downloadedPath != null)
                      Text(
                        'Saved: ${app.updates.downloadedPath}',
                        style: const TextStyle(
                            fontSize: 10, color: Color(0xFF6EE7B7)),
                      ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: app.updates.checking
                              ? null
                              : () async {
                                  await app.updates.checkNow();
                                  if (context.mounted &&
                                      app.updates.available != null) {
                                    await showUpdateDialog(context, app);
                                  }
                                },
                          icon: const Icon(Icons.system_update_alt, size: 18),
                          label: Text(
                              app.updates.checking ? 'Checking…' : 'Check now'),
                        ),
                        if (app.updates.available != null)
                          FilledButton.icon(
                            onPressed: () => showUpdateDialog(context, app),
                            icon: const Icon(Icons.download, size: 18),
                            label: Text(
                              'Update ${app.updates.available!.tagName}',
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Checks GitHub Releases at most once every 24 hours. The new VPK is saved to ux0:data/ABSOR0001/updates/ and installed from VitaShell.',
                      style: TextStyle(fontSize: 10, color: Color(0xFF8E9AAE)),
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
                    const Text('Storage & sync',
                        style: TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 8),
                    Text(
                        'Downloads: ${formatBytes(app.downloads.totalDownloadedBytes)} '
                        '(${app.downloads.entries.where((e) => e.completed).length} files)'),
                    Text('Data folder: ${app.downloads.dataRoot}'),
                    Text('Pending progress sync: $pending'),
                    Text(
                        'Custom CA certificate: ${caExists ? "installed" : "none"} '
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
                          label: Text(caExists
                              ? 'Disable custom CA'
                              : 'Enable custom CA'),
                        ),
                      ],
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
                    const Text('Download folder',
                        style: TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    Text(
                      app.downloads.downloadRoot,
                      style: const TextStyle(
                          fontSize: 13, color: Color(0xFF93C5FD)),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Each book is saved in its own subfolder here. Changing this folder '
                      'affects new downloads; use Move existing downloads to relocate '
                      'files already on the card.',
                      style: TextStyle(fontSize: 11, color: Color(0xFF8E9AAE)),
                    ),
                    if (app.downloads.statusMessage != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        app.downloads.statusMessage!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 11, color: Color(0xFF93C5FD)),
                      ),
                    ],
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          onPressed: app.downloads.moving
                              ? null
                              : () => _changeDownloadRoot(context, app),
                          icon: const Icon(Icons.folder_open),
                          label: const Text('Change folder'),
                        ),
                        OutlinedButton.icon(
                          onPressed: app.downloads.moving ||
                                  app.downloads.entries.isEmpty
                              ? null
                              : () => _moveDownloads(context, app),
                          icon: const Icon(Icons.drive_file_move),
                          label: Text(app.downloads.moving
                              ? 'Moving…'
                              : 'Move existing downloads'),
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
                          style: TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 6),
                      const Text('Auto-dim screen after inactivity',
                          style: TextStyle(
                              fontSize: 12, color: Color(0xFFB6C2D4))),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          for (final e in ScreenDimController.options.entries)
                            ChoiceChip(
                              visualDensity: VisualDensity.compact,
                              label: Text(e.value,
                                  style: const TextStyle(fontSize: 12)),
                              selected: app.screenDim.autoDimSeconds == e.key,
                              onSelected: (_) =>
                                  app.screenDim.setAutoDimSeconds(e.key),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        app.screenDim.available
                            ? 'Idle drops the backlight to its lowest level; any button or touch wakes it. '
                                'Playback and downloads keep running while dimmed.'
                            : 'Brightness control is unavailable on this build.',
                        style: const TextStyle(
                            fontSize: 11, color: Color(0xFF8E9AAE)),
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
                    const Text('About Absorb Vita',
                        style: TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    const Text(
                      'An Audiobookshelf client built for the PS Vita using flutter-vita.\n\n'
                      'Downloads stream directly to ux0: and resume after interruption. '
                      'Playback supports MP3, M4A/AAC, WAV, FLAC and OGG Vorbis audio; OGG '
                      'Opus is not supported yet. Playback speed is fixed at 1.0.\n\n'
                      'Read streams ebook/comic pages on demand over Wi-Fi (fast even for large CBZ); '
                      'Save offline stores the whole file. CBZ/ZIP manga and EPUB books open in the swipe '
                      'reader: swipe pages (or D-pad / L / R), switch Horizontal (landscape pages filling the '
                      'screen, swipe sideways) / Vertical (upright pages, swipe up/down), '
                      'and toggle LTR / RTL for manga.\n\n'
                      'Rear touch is disabled. Player and Reader have a lock icon: touch/buttons are blocked until you hold SELECT for ~1 second.\n\n'
                      'Written mostly by DeepSeek. Tested on a PS Vita PCH-2000 Slim.\n\n'
                      'Based on the Absorb app by pounat (https://github.com/pounat/absorb) '
                      'for its UX and feature set; independent native PS Vita implementation, '
                      'no Absorb code or assets included.\n\n'
                      'Personal hobby project for personal use only, to enjoy my own '
                      'books on PS Vita via my own Audiobookshelf server. No books or '
                      'media are included or distributed.',
                      style: TextStyle(
                          fontSize: 12, height: 1.4, color: Color(0xFFB6C2D4)),
                    ),
                    const SizedBox(height: 8),
                    TextButton.icon(
                      onPressed: () => _showLicenses(context),
                      icon: const Icon(Icons.description_outlined, size: 16),
                      label: const Text('Licenses & notices'),
                    ),
                    const SizedBox(height: 2),
                    const Text(
                      'Buttons: D-pad / left stick moves focus, ✕ activates, ○ goes back.\n'
                      'Library: L/R switch library, △ sort, □ refresh, SELECT downloads, START player.\n'
                      'Book: START plays/streams, □ downloads or pauses/resumes; for an ebook-only item □ opens the reader.\n'
                      'Player: START play/pause, L/R ±30s, △/□ previous/next chapter, SELECT chapters.\n'
                      'Reader: swipe or D-pad / L/R turns pages, △ switches Horizontal/Vertical, □ toggles RTL on comics.',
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
                  if (context.mounted)
                    Navigator.of(context).popUntil((r) => r.isFirst);
                },
                icon: const Icon(Icons.logout),
                label: const Text('Sign out'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _changeDownloadRoot(
      BuildContext context, AbsAppState app) async {
    final chosen = await showDialog<String>(
      context: context,
      builder: (_) => _DownloadFolderDialog(
        current: app.downloads.downloadRoot,
        dataRoot: app.downloads.dataRoot,
      ),
    );
    if (chosen == null || !context.mounted) return;
    final ok = app.downloads.setDownloadRoot(chosen);
    if (!context.mounted) return;
    final msg = app.downloads.statusMessage ??
        (ok ? 'Folder updated' : 'Could not update folder');
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _moveDownloads(BuildContext context, AbsAppState app) async {
    final result = await app.downloads.moveDownloads();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(result)));
  }

  Future<void> _showLicenses(BuildContext context) async {
    const paths = [
      'LICENSE',
      'NOTICE.md',
      'third_party/flutter-vita/LICENSE',
      'third_party/flutter-vita/NOTICE',
    ];
    final sections = <String>[];
    for (final path in paths) {
      try {
        final text = await rootBundle.loadString(path);
        sections.add('=== $path ===\n$text');
      } catch (_) {
        sections.add('=== $path ===\n(not available)');
      }
    }
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Licenses & notices'),
        content: SizedBox(
          width: 520,
          height: 380,
          child: SingleChildScrollView(
            child: Text(
              sections.join('\n\n'),
              style: const TextStyle(fontSize: 10, height: 1.35),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}

class _DownloadFolderDialog extends StatefulWidget {
  final String current;
  final String dataRoot;

  const _DownloadFolderDialog({required this.current, required this.dataRoot});

  @override
  State<_DownloadFolderDialog> createState() => _DownloadFolderDialogState();
}

class _DownloadFolderDialogState extends State<_DownloadFolderDialog> {
  late final TextEditingController _controller;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.current);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final raw = _controller.text;
    final err = DownloadManager.validateDownloadRoot(raw);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    Navigator.of(context).pop(DownloadManager.normalizeDownloadRoot(raw));
  }

  @override
  Widget build(BuildContext context) {
    final presets = <String>{
      DownloadManager.defaultDownloadRoot,
      '${widget.dataRoot}/downloads',
      widget.current,
    }.where((p) => p.isNotEmpty).toList();
    return AlertDialog(
      title: const Text('Download folder'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Books are saved in a subfolder inside this folder. Use a Vita device path, e.g. ux0:music/Audiobooks.',
              style: TextStyle(fontSize: 12, color: Color(0xFF8E9AAE)),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _controller,
              decoration: InputDecoration(
                labelText: 'Folder path',
                errorText: _error,
              ),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              onSubmitted: (_) => _save(),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final preset in presets)
                  ActionChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(preset, style: const TextStyle(fontSize: 11)),
                    onPressed: () {
                      _controller.text = preset;
                      setState(() => _error = null);
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _save,
          child: const Text('Save folder'),
        ),
      ],
    );
  }
}
