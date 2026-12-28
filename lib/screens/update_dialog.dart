import 'package:flutter/material.dart';

import '../app_state.dart';

/// Compact bar shown at the top of the library when a newer GitHub release is
/// available. Tap it to open the update dialog.
class UpdateBanner extends StatelessWidget {
  final AbsAppState app;

  const UpdateBanner({super.key, required this.app});

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: app.updates,
        builder: (context, _) {
          final updates = app.updates;
          final info = updates.available;
          if (!updates.showBanner || info == null) {
            return const SizedBox.shrink();
          }
          final label =
              info.tagName.startsWith('v') ? info.tagName : 'v${info.tagName}';
          return Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () => showUpdateDialog(context, app),
              child: Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                color: const Color(0xFF10261F),
                child: Row(
                  children: [
                    const Icon(Icons.system_update,
                        size: 16, color: Color(0xFF6EE7B7)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Update available: $label — tap to download the new VPK',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF6EE7B7),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const Icon(Icons.chevron_right,
                        size: 18, color: Color(0xFF6EE7B7)),
                  ],
                ),
              ),
            ),
          );
        },
      );
}

Future<void> showUpdateDialog(BuildContext context, AbsAppState app) {
  return showDialog<void>(
    context: context,
    builder: (_) => _UpdateDialog(app: app),
  );
}

class _UpdateDialog extends StatelessWidget {
  final AbsAppState app;

  const _UpdateDialog({required this.app});

  static String _prettyBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes >= 1048576) return '${(bytes / 1048576).toStringAsFixed(1)} MB';
    if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '$bytes B';
  }

  @override
  Widget build(BuildContext context) {
    final updates = app.updates;
    return AnimatedBuilder(
      animation: updates,
      builder: (context, _) {
        final info = updates.available;
        final tag = info == null
            ? ''
            : (info.tagName.startsWith('v')
                ? info.tagName
                : 'v${info.tagName}');
        final notes = info?.notes.trim() ?? '';
        final downloading = updates.downloading;
        final downloaded = updates.downloadedPath;
        final progress = updates.totalBytes > 0
            ? (updates.downloadedBytes / updates.totalBytes).clamp(0.0, 1.0)
            : null;
        return AlertDialog(
          title: Text(
            info == null
                ? 'Absorb Vita v${updates.currentVersion}'
                : 'Update $tag available',
          ),
          content: SizedBox(
            width: 560,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Installed: v${updates.currentVersion}'
                    '${info != null ? '  •  Latest: $tag' : ''}',
                    style:
                        const TextStyle(fontSize: 12, color: Color(0xFF93C5FD)),
                  ),
                  const SizedBox(height: 8),
                  if (info != null) ...[
                    if (notes.isNotEmpty) ...[
                      const Text('Release notes',
                          style: TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 4),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 190),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0C0E12),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFF1E2A38)),
                          ),
                          child: SingleChildScrollView(
                            child: Text(
                              notes,
                              style: const TextStyle(
                                fontSize: 11,
                                height: 1.35,
                                color: Color(0xFFB6C2D4),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (downloading) ...[
                      LinearProgressIndicator(value: progress),
                      const SizedBox(height: 4),
                      Text(
                        'Downloading VPK… ${_prettyBytes(updates.downloadedBytes)}'
                        '${updates.totalBytes > 0 ? ' / ${_prettyBytes(updates.totalBytes)}' : ''}',
                        style: const TextStyle(
                            fontSize: 11, color: Color(0xFF93C5FD)),
                      ),
                    ] else if (downloaded != null) ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF10261F),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFF1E4A3A)),
                        ),
                        child: Text(
                          'Downloaded to:\n$downloaded\n\nOpen VitaShell, browse to that folder, highlight the VPK and press ✕ to install. '
                          'Your login, downloads and settings are kept when installing over the same title ID.',
                          style: const TextStyle(
                            fontSize: 11,
                            height: 1.4,
                            color: Color(0xFFB6F5DB),
                          ),
                        ),
                      ),
                    ] else ...[
                      const Text(
                        'The VPK is downloaded to ux0:data/ABSOR0001/updates/. '
                        'After it finishes, install it from VitaShell (press ✕ on the VPK). '
                        'Progress resumes from a partial download if interrupted.',
                        style:
                            TextStyle(fontSize: 11, color: Color(0xFF8E9AAE)),
                      ),
                    ],
                    if (updates.downloadError != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Download error: ${updates.downloadError}',
                        style: const TextStyle(
                            fontSize: 11, color: Color(0xFFFFB4AB)),
                      ),
                    ],
                  ] else ...[
                    if (updates.checking)
                      const LinearProgressIndicator()
                    else
                      Text(
                        updates.message ?? 'No update information yet.',
                        style: const TextStyle(
                            fontSize: 12, color: Color(0xFFB6C2D4)),
                      ),
                    const SizedBox(height: 8),
                    const Text(
                      'Automatic checks run at most once every 24 hours when the app starts. '
                      'You can also check manually in Settings → Updates.',
                      style: TextStyle(fontSize: 11, color: Color(0xFF8E9AAE)),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            if (info != null && downloaded == null) ...[
              if (!downloading)
                TextButton(
                  onPressed: () {
                    updates.skipVersion(info.tagName);
                    Navigator.of(context).pop();
                  },
                  child: const Text('Skip this version'),
                ),
              FilledButton.icon(
                onPressed: downloading ? null : () => updates.downloadUpdate(),
                icon: const Icon(Icons.download, size: 18),
                label: Text(
                  downloading
                      ? 'Downloading…'
                      : (updates.downloadedBytes > 0
                          ? 'Resume VPK'
                          : 'Download VPK'),
                ),
              ),
            ],
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child:
                  Text(info != null && downloaded == null ? 'Later' : 'Close'),
            ),
          ],
        );
      },
    );
  }
}
