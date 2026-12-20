import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:volnaya/download_batch.dart';

void main() {
  test(
    'downloads each track once, skips existing files and continues after errors',
    () async {
      final attempted = <String>[];
      final batch = DownloadBatch(
        isDownloaded: (track) async => track['id'] == 'existing',
        download: (track) async {
          attempted.add(track['id'] as String);
          if (track['id'] == 'bad') throw StateError('offline');
        },
      );
      await batch.start([
        {'id': 'existing'},
        {'id': 'bad'},
        {'id': 'good'},
        {'id': 'good'},
      ]);
      expect(attempted, ['bad', 'good']);
      expect(batch.total, 3);
      expect(batch.completed, 3);
      expect(batch.skipped, 1);
      expect(batch.downloaded, 1);
      expect(batch.failures.single.track['id'], 'bad');
      expect(batch.running, false);
      batch.dispose();
    },
  );

  test(
    'cancellation finishes the current file and leaves later files alone',
    () async {
      final pending = Completer<void>();
      final attempted = <String>[];
      final batch = DownloadBatch(
        isDownloaded: (_) async => false,
        download: (track) {
          attempted.add(track['id'] as String);
          return pending.future;
        },
      );
      final running = batch.start([
        {'id': 'first'},
        {'id': 'second'},
      ]);
      await Future<void>.delayed(Duration.zero);
      batch.cancel();
      pending.complete();
      await running;
      expect(attempted, ['first']);
      expect(batch.completed, 1);
      expect(batch.cancelling, true);
      batch.dispose();
    },
  );
}
