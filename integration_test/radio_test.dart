import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:volnaya/playback.dart';
import 'package:volnaya/play_queue.dart';
import 'package:volnaya/radio_source.dart';
import 'package:volnaya/radio_station.dart';
import 'package:volnaya/core.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  testWidgets('packaged radio adapter fills a queue from YouTube Music', (
    tester,
  ) async {
    final player = Playback(PluginAudioBackend());
    final played = <String>[];
    final queue = PlayQueue(player, (track) async {
      played.add(track['id'] as String);
    });
    final radio = RadioStation(queue, RadioSource.fetch);
    final seeds = [
      {
        'id': 'dQw4w9WgXcQ',
        'title': 'Test',
        'url': 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
      },
      {
        'id': 'eYuUAGXN0KM',
        'title': 'Second track',
        'url': 'https://www.youtube.com/watch?v=eYuUAGXN0KM',
      },
    ];
    await radio.start(seeds, title: 'test', fromPlaylist: true);
    expect(radio.error, isNull);
    expect(radio.active, true);
    expect(radio.strategy, 'temporary_playlist');
    expect(queue.tracks.length, greaterThan(2));
    expect(queue.tracks.first['id'], 'dQw4w9WgXcQ');
    expect(played, ['dQw4w9WgXcQ']);
    expect(
      queue.tracks.skip(1).every((t) => RadioSource.youtubeId(t) != null),
      true,
    );
    radio.dispose();
    queue.dispose();
    player.dispose();
  });
  testWidgets('radio starts seed and advances to a recommended stream', (
    tester,
  ) async {
    final player = Playback(PluginAudioBackend());
    await player.backend.setVolume(0);
    final queue = PlayQueue(
      player,
      (track) =>
          player.play(track, () => Extractor.resolve(track['url'] as String)),
    );
    final radio = RadioStation(queue, RadioSource.fetch);
    await radio.start([
      {
        'id': 'dQw4w9WgXcQ',
        'title': 'Test',
        'url': 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
      },
    ], title: 'test');
    expect(radio.error, isNull);
    expect(player.error, isNull);
    expect(queue.tracks.length, greaterThan(1));
    for (
      var i = 0;
      i < 120 && player.position == Duration.zero && player.error == null;
      i++
    ) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(player.error, isNull);
    expect(player.position, greaterThan(Duration.zero));
    final nextId = queue.tracks[1]['id'];
    await queue.next();
    for (
      var i = 0;
      i < 120 && player.position == Duration.zero && player.error == null;
      i++
    ) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(player.error, isNull);
    expect(player.current?['id'], nextId);
    expect(player.duration, greaterThan(Duration.zero));
    expect(player.position, greaterThan(Duration.zero));
    radio.dispose();
    queue.dispose();
    player.dispose();
  });
}
