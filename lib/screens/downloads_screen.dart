import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../player.dart';
import '../theme.dart';

class DownloadsScreen extends StatelessWidget {
  const DownloadsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AbsAppState>();
    final downloads = app.downloads;
    final entries = downloads.entries;

    return Scaffold(
      appBar: VitaHeader(
        title: 'Downloads',
        subtitle: '${entries.where((e) => e.completed).length} files • '
            '${formatBytes(downloads.totalDownloadedBytes)} on ux0:',
        showBack: true,
        actions: [
          if (downloads.active != null || downloads.paused)
            IconButton(
              tooltip: downloads.paused ? 'Resume all' : 'Pause all',
              icon: Icon(downloads.paused ? Icons.play_arrow : Icons.pause),
              onPressed: downloads.paused ? downloads.resume : downloads.pause,
            ),
        ],
      ),
      body: AnimatedBuilder(
        animation: downloads,
        builder: (_, __) {
          if (entries.isEmpty) {
            return const Center(
              child: Text(
                'No downloads yet. Open a book and press Download.',
                style: TextStyle(fontSize: 14, color: Color(0xFF8E9AAE)),
              ),
            );
          }
          final sorted = [...entries]..sort((a, b) {
              if (a.completed != b.completed) return a.completed ? 1 : -1;
              return a.title.compareTo(b.title);
            });
          return Column(
            children: [
              if (downloads.statusMessage != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 6, 14, 2),
                  child: Text(
                    downloads.statusMessage!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style:
                        const TextStyle(fontSize: 12, color: Color(0xFF93C5FD)),
                  ),
                ),
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: sorted.length,
                  itemBuilder: (_, i) {
                    final e = sorted[i];
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Row(
                          children: [
                            Icon(
                              e.completed
                                  ? Icons.check_circle
                                  : e.paused
                                      ? Icons.pause_circle
                                      : Icons.downloading,
                              color: e.completed
                                  ? const Color(0xFF6EE7B7)
                                  : const Color(0xFF93C5FD),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    e.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600),
                                  ),
                                  const SizedBox(height: 4),
                                  VitaBar(
                                    value: e.completed ? 1 : e.fraction,
                                    color: e.completed
                                        ? const Color(0xFF6EE7B7)
                                        : const Color(0xFF93C5FD),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    e.completed
                                        ? 'Complete • ${formatBytes(e.downloadedBytes)}'
                                        : '${(e.fraction * 100).toStringAsFixed(0)}% • '
                                            '${formatBytes(e.downloadedBytes)} / ${formatBytes(e.totalBytes)}'
                                            '${e.error != null ? ' • ${e.error}' : ''}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontSize: 11, color: Color(0xFF8E9AAE)),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            if (e.completed)
                              IconButton(
                                tooltip: 'Delete file',
                                icon:
                                    const Icon(Icons.delete_outline, size: 19),
                                onPressed: () {
                                  downloads.cancel(e);
                                  if (app.player.book?.id == e.itemId) {
                                    app.player.stop();
                                  }
                                },
                              )
                            else
                              IconButton(
                                tooltip: 'Cancel / remove',
                                icon: const Icon(Icons.close, size: 19),
                                onPressed: () => downloads.cancel(e),
                              ),
                          ],
                        ),
                      ),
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
}
