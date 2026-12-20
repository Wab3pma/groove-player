import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:volnaya/core.dart';
import 'package:volnaya/playback.dart';
import 'package:volnaya/stream_resolver.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  testWidgets('online stream starts and seeks', (tester) async {
    final player = Playback(PluginAudioBackend());
    await player.backend.setVolume(0);
    const url = 'https://www.youtube.com/watch?v=a70nIMRxfWg';
    final cache = StreamResolver(Extractor.resolve);
    final initial = Stopwatch()..start();
    final stream = await cache.resolve(url);
    initial.stop();
    final reused = Stopwatch()..start();
    expect(await cache.resolve(url), stream);
    reused.stop();
    expect(reused.elapsed, lessThan(const Duration(seconds: 1)));
    debugPrint(
      'Stream resolution: first ${initial.elapsedMilliseconds} ms, cached ${reused.elapsedMilliseconds} ms',
    );
    await player.play({
      'id': 'a70nIMRxfWg',
      'url': url,
    }, () => cache.resolve(url));
    for (
      var i = 0;
      i < 200 && player.duration == Duration.zero && player.error == null;
      i++
    ) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(player.error, isNull);
    expect(player.duration.inSeconds, greaterThan(30));
    final target = player.duration ~/ 3;
    await player.backend.seek(target);
    for (var i = 0; i < 200; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      final position = await player.backend.getPosition();
      if (position != null &&
          position >= target &&
          position < target + const Duration(seconds: 15)) {
        break;
      }
    }
    final position = await player.backend.getPosition();
    expect(position, isNotNull);
    expect(
      position!.inSeconds,
      inInclusiveRange(target.inSeconds, target.inSeconds + 15),
    );
    player.dispose();
  });
}
