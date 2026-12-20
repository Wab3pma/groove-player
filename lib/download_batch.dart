import 'package:flutter/foundation.dart';

typedef DownloadTrack = Map<String, dynamic>;

class DownloadFailure {
  const DownloadFailure(this.track, this.error);
  final DownloadTrack track;
  final Object error;
}

/// Sequential downloads preserve per-track results and can stop after the current file.
class DownloadBatch extends ChangeNotifier {
  DownloadBatch({required this.isDownloaded, required this.download});
  final Future<bool> Function(DownloadTrack track) isDownloaded;
  final Future<void> Function(DownloadTrack track) download;
  bool running = false, visible = false, cancelling = false, _disposed = false;
  int total = 0, completed = 0, downloaded = 0, skipped = 0;
  final List<DownloadFailure> failures = [];

  Future<void> start(List<DownloadTrack> source) async {
    if (running || _disposed) return;
    final seen = <String>{};
    final tracks = <DownloadTrack>[];
    for (final track in source) {
      final id = track['id'];
      if (id is String && id.isNotEmpty && seen.add(id)) {
        tracks.add(Map<String, dynamic>.of(track));
      }
    }
    total = tracks.length;
    completed = downloaded = skipped = 0;
    failures.clear();
    cancelling = false;
    running = true;
    visible = true;
    _notify();
    for (final track in tracks) {
      if (cancelling || _disposed) break;
      try {
        if (await isDownloaded(track)) {
          skipped++;
        } else {
          await download(track);
          downloaded++;
        }
      } catch (error) {
        failures.add(DownloadFailure(track, error));
      }
      completed++;
      _notify();
    }
    running = false;
    _notify();
  }

  void cancel() {
    if (running) {
      cancelling = true;
      _notify();
    }
  }

  void dismiss() {
    if (!running) {
      visible = false;
      _notify();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    cancelling = true;
    super.dispose();
  }
}
