import 'package:flutter/material.dart';

import '../boot_log.dart';
import '../theme.dart';

/// Shown until the app has finished starting.
///
/// It is the first thing drawn, so a console that never gets past the splash
/// still shows this screen: the lines below are the boot log, also written to
/// `ux0:data/ABSOR0001/boot.log`.
class BootScreen extends StatefulWidget {
  final bool failed;

  const BootScreen({super.key, this.failed = false});

  @override
  State<BootScreen> createState() => _BootScreenState();
}

class _BootScreenState extends State<BootScreen> {
  @override
  void initState() {
    super.initState();
    // Keep the log on screen while start-up runs.
    Future<void>.delayed(const Duration(milliseconds: 400), _tick);
  }

  void _tick() {
    if (!mounted) return;
    setState(() {});
    if (!widget.failed) {
      Future<void>.delayed(const Duration(milliseconds: 400), _tick);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lines = BootLog.lines;
    final tail = lines.length > 12 ? lines.sublist(lines.length - 12) : lines;
    return Scaffold(
      appBar: const VitaHeader(
        title: 'Absorb Vita',
        subtitle: 'Starting…',
      ),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.failed)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF4A1E24),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Text(
                  'Start-up failed. The details are below and in '
                  'ux0:data/ABSOR0001/boot.log.',
                  style: TextStyle(color: Color(0xFFFFD5D8), fontSize: 14),
                ),
              )
            else
              const Row(
                children: [
                  SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  SizedBox(width: 12),
                  Text('Starting…', style: TextStyle(fontSize: 15)),
                ],
              ),
            const SizedBox(height: 14),
            Expanded(
              child: SingleChildScrollView(
                child: Text(
                  tail.join('\n'),
                  style: const TextStyle(
                    fontSize: 11,
                    height: 1.35,
                    color: Color(0xFFB6C2D4),
                    fontFamily: 'monospace',
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
