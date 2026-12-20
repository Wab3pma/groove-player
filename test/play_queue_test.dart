import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:volnaya/playback.dart';
import 'package:volnaya/play_queue.dart';
import 'playback_test.dart' show FakeBackend;

void main() {
  test(
    'queue supports next, enqueue, reorder and removal without losing current track',
    () async {
      final backend = FakeBackend();
      final player = Playback(backend);
      final started = <String>[];
      final queue = PlayQueue(player, (track) async {
        started.add(track['id'] as String);
      }, random: Random(3));
      Map<String, dynamic> track(String id) => {'id': id};
      await queue.start([track('a'), track('b'), track('c')], 0);
      await queue.add(track('x'), next: true);
      expect(queue.tracks.map((e) => e['id']), ['a', 'x', 'b', 'c']);
      queue.reorder(0, 4);
      expect(queue.index, 3);
      await queue.removeAt(0);
      expect(queue.index, 2);
      expect(queue.tracks[queue.index]['id'], 'a');
      await queue.playAt(0);
      await queue.next();
      expect(started, ['a', 'b', 'c']);
      queue.dispose();
      player.dispose();
    },
  );
  test('completion advances, repeat one replays, repeat all wraps', () async {
    final backend = FakeBackend();
    final player = Playback(backend);
    final started = <String>[];
    final queue = PlayQueue(player, (track) async {
      started.add(track['id'] as String);
    });
    await queue.start([
      {'id': 'a'},
      {'id': 'b'},
    ], 0);
    backend.completionEvents.add(null);
    await Future<void>.delayed(Duration.zero);
    expect(started, ['a', 'b']);
    queue.cycleRepeat(); // all
    backend.completionEvents.add(null);
    await Future<void>.delayed(Duration.zero);
    expect(started.last, 'a');
    queue.cycleRepeat(); // one
    backend.completionEvents.add(null);
    await Future<void>.delayed(Duration.zero);
    expect(started, ['a', 'b', 'a', 'a']);
    queue.dispose();
    player.dispose();
  });
  test(
    'removing the current track starts the next or clears playback',
    () async {
      final backend = FakeBackend();
      final player = Playback(backend);
      final started = <String>[];
      final queue = PlayQueue(player, (track) async {
        started.add(track['id'] as String);
      });
      await queue.start([
        {'id': 'a'},
        {'id': 'b'},
      ], 0);
      await queue.removeAt(0);
      expect(started, ['a', 'b']);
      expect(queue.index, 0);
      await queue.removeAt(0);
      expect(queue.hasCurrent, false);
      expect(queue.tracks, isEmpty);
      queue.dispose();
      player.dispose();
    },
  );
  test('repeat all also repeats a one-track queue', () async {
    final backend = FakeBackend();
    final player = Playback(backend);
    var plays = 0;
    final queue = PlayQueue(player, (_) async {
      plays++;
    });
    await queue.start([
      {'id': 'a'},
    ], 0);
    queue.cycleRepeat();
    await queue.next(automatic: true);
    expect(plays, 2);
    queue.dispose();
    player.dispose();
  });
}
