import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:volnaya/core.dart';
import 'package:volnaya/groove_audio_handler.dart';
import 'package:volnaya/playback.dart';
import 'package:volnaya/play_queue.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  // This test requires the host to send Android media pause/play key events
  // after GROOVE_MEDIA_SESSION_READY, so it is opt-in for device testing.
  testWidgets(
    'Android media notification controls active playback',
    (tester) async {
      final handler = await AudioService.init(
        builder: GrooveAudioHandler.new,
        config: const AudioServiceConfig(
          androidNotificationChannelId: 'com.example.volnaya.playback',
          androidNotificationChannelName: 'Groove · воспроизведение',
          androidNotificationIcon: 'drawable/ic_stat_groove',
          androidStopForegroundOnPause: false,
        ),
      );
      await handler.configureSession();
      final player = Playback(PluginAudioBackend());
      final queue = PlayQueue(player, (track) async {
        await handler.activate();
        await player.play(
          track,
          () => Extractor.resolve(track['url'] as String),
        );
      });
      handler.attach(player, queue);
      await player.backend.setVolume(0);
      await queue.start([
        {
          'id': 'J7NFL-eOxiQ',
          'title': 'Groove notification test',
          'artist': 'Test artist',
          'url': 'https://www.youtube.com/watch?v=J7NFL-eOxiQ',
        },
      ], 0);
      for (
        var i = 0;
        i < 200 && player.position == Duration.zero && player.error == null;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(player.error, isNull);
      expect(player.position, greaterThan(Duration.zero));
      expect(handler.mediaItem.value?.title, 'Groove notification test');
      var paused = false, resumed = false;
      void observe() {
        if (!player.playing) paused = true;
        if (paused && player.playing) resumed = true;
      }

      player.addListener(observe);
      debugPrint('GROOVE_MEDIA_SESSION_READY');
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(seconds: 35)),
      );
      expect(
        paused,
        isTrue,
        reason: 'Android media pause command was not received',
      );
      expect(
        resumed,
        isTrue,
        reason: 'Android media play command was not received',
      );
      player.removeListener(observe);
      await handler.stop();
      await handler.close();
      queue.dispose();
      player.dispose();
    },
    skip: !const bool.fromEnvironment('GROOVE_EXTERNAL_MEDIA_KEYS'),
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
