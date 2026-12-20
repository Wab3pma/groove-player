import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:volnaya/playback.dart';
import 'package:volnaya/play_queue.dart';
import 'package:volnaya/radio_station.dart';
import 'package:volnaya/radio_source.dart';
import 'playback_test.dart' show FakeBackend;

Map<String, dynamic> track(String id) => {
  'id': id,
  'title': id,
  'url': 'https://www.youtube.com/watch?v=$id',
};

void main() {
  test(
    'playlist radio samples seeds, removes duplicates and ends on explicit replacement',
    () async {
      final player = Playback(FakeBackend());
      final played = <String>[];
      final queue = PlayQueue(player, (t) async {
        played.add(t['id'] as String);
      });
      final seenSeeds = <List<String>>[];
      final radio = RadioStation(queue, (ids, playlist) async {
        seenSeeds.add(ids);
        expect(playlist, hasLength(5));
        return RadioBatch([
          track('A0000000001'),
          track('B0000000001'),
          track('B0000000001'),
          track('B0000000002'),
        ], strategy: 'temporary_playlist');
      });
      await radio.start(
        [for (var i = 1; i <= 5; i++) track('A000000000$i')],
        title: 'Mix',
        fromPlaylist: true,
      );
      expect(seenSeeds.single, ['A0000000001', 'A0000000003', 'A0000000005']);
      expect(queue.tracks.map((t) => t['id']), [
        'A0000000001',
        'B0000000001',
        'B0000000002',
      ]);
      expect(played, ['A0000000001']);
      expect(radio.active, true);
      expect(radio.strategy, 'temporary_playlist');
      await queue.start([track('C0000000001')], 0);
      expect(radio.active, false);
      radio.dispose();
      queue.dispose();
      player.dispose();
    },
  );
  test(
    'in-flight radio results cannot replace a newly selected queue',
    () async {
      final player = Playback(FakeBackend());
      final queue = PlayQueue(player, (_) async {});
      final result = Completer<RadioBatch>();
      final radio = RadioStation(queue, (_, _) => result.future);
      final pending = radio.start([track('A0000000001')], title: 'A');
      await queue.start([track('C0000000001')], 0);
      result.complete(RadioBatch([track('B0000000001')]));
      await pending;
      expect(queue.tracks.single['id'], 'C0000000001');
      expect(radio.active, false);
      radio.dispose();
      queue.dispose();
      player.dispose();
    },
  );
  test('end of queue waits for radio and resumes after refill', () async {
    final backend = FakeBackend();
    final player = Playback(backend);
    final played = <String>[];
    final queue = PlayQueue(player, (t) async {
      played.add(t['id'] as String);
    });
    final refill = Completer<RadioBatch>();
    var calls = 0;
    final radio = RadioStation(queue, (_, _) {
      calls++;
      return calls == 1
          ? Future.value(RadioBatch([track('B0000000001')]))
          : refill.future;
    });
    await radio.start([track('A0000000001')], title: 'A');
    await queue.next(automatic: true);
    await Future<void>.delayed(Duration.zero);
    expect(radio.loading, true);
    await queue.next(automatic: true);
    expect(queue.waitingAtEnd, true);
    refill.complete(RadioBatch([track('C0000000001')]));
    await Future<void>.delayed(Duration.zero);
    expect(played, ['A0000000001', 'B0000000001', 'C0000000001']);
    expect(queue.waitingAtEnd, false);
    radio.dispose();
    queue.dispose();
    player.dispose();
  });
  test(
    'stopping radio prevents an in-flight refill from modifying queue',
    () async {
      final player = Playback(FakeBackend());
      final queue = PlayQueue(player, (_) async {});
      final refill = Completer<RadioBatch>();
      var calls = 0;
      final radio = RadioStation(queue, (_, _) {
        calls++;
        return calls == 1
            ? Future.value(RadioBatch([track('B0000000001')]))
            : refill.future;
      });
      await radio.start([track('A0000000001')], title: 'A');
      await queue.next(automatic: true);
      await Future<void>.delayed(Duration.zero);
      radio.stop();
      refill.complete(RadioBatch([track('C0000000001')]));
      await Future<void>.delayed(Duration.zero);
      expect(queue.tracks.length, 2);
      expect(radio.active, false);
      radio.dispose();
      queue.dispose();
      player.dispose();
    },
  );
}
