import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:volnaya/playback.dart';
import 'package:volnaya/audio_source.dart';

class FakeBackend implements AudioBackend {
  final positionEvents = StreamController<Duration>.broadcast(sync: true);
  final durationEvents = StreamController<Duration>.broadcast(sync: true);
  final stateEvents = StreamController<bool>.broadcast(sync: true);
  final completionEvents = StreamController<void>.broadcast(sync: true);
  final List<Duration> seeks = [];
  final playCompleter = Completer<void>();
  Duration? reportedDuration;
  @override
  Stream<Duration> get positions => positionEvents.stream;
  @override
  Stream<Duration> get durations => durationEvents.stream;
  @override
  Stream<bool> get states => stateEvents.stream;
  @override
  Stream<String> get errors => const Stream.empty();
  @override
  Stream<void> get completions => completionEvents.stream;
  @override
  Future<void> play(AudioSource source, {required bool local}) =>
      playCompleter.future;
  @override
  Future<Duration?> getDuration() async => reportedDuration;
  @override
  Future<Duration?> getPosition() async => null;
  @override
  Future<void> seek(Duration position) async {
    seeks.add(position);
  }

  @override
  Future<void> pause() async {}
  @override
  Future<void> resume() async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> setRepeat(bool repeat) async {}
  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<void> dispose() async {
    await positionEvents.close();
    await durationEvents.close();
    await stateEvents.close();
    await completionEvents.close();
  }
}

void main() {
  test(
    'duration received during startup is retained and scrubbing commits once',
    () async {
      final backend = FakeBackend();
      final player = Playback(backend);
      final started = player.play({
        'id': 'a',
        'duration': 100,
      }, () async => AudioSource('https://example.com/a'));
      await Future<void>.delayed(Duration.zero);
      backend.durationEvents.add(const Duration(seconds: 80));
      backend.playCompleter.complete();
      await started;
      expect(player.duration, const Duration(seconds: 80));
      player.beginSeek();
      player.previewSeek(.5);
      backend.positionEvents.add(const Duration(seconds: 2));
      expect(player.position, const Duration(seconds: 40));
      expect(backend.seeks, isEmpty);
      await player.endSeek(.75);
      expect(backend.seeks, [const Duration(seconds: 60)]);
      expect(player.position, const Duration(seconds: 60));
      player.dispose();
    },
  );
  test('metadata supplies duration when engine has not reported one', () async {
    final backend = FakeBackend();
    final player = Playback(backend);
    backend.playCompleter.complete();
    await player.play({
      'id': 'a',
      'duration': 125,
    }, () async => AudioSource('https://example.com/a'));
    expect(player.duration, const Duration(seconds: 125));
    expect(player.canSeek, isTrue);
    player.dispose();
  });

  test(
    'failed resolution shows stopped state and play retries the track',
    () async {
      final backend = FakeBackend();
      final player = Playback(backend);
      backend.playCompleter.complete();
      var attempts = 0;
      Future<AudioSource> resolve() async {
        if (++attempts == 1) throw Exception('network');
        return AudioSource('https://example.com/a');
      }

      await player.play({'id': 'a'}, resolve);
      expect(player.error, contains('network'));
      expect(player.playing, isFalse);
      await player.toggle();
      expect(attempts, 2);
      expect(player.error, isNull);
      player.dispose();
    },
  );
}
