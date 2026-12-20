import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:volnaya/android_stream_selector.dart';
import 'package:volnaya/audio_source.dart';
import 'package:volnaya/playback.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  testWidgets(
    '403 falls back to a playable Android client stream',
    (tester) async {
      const page = 'https://www.youtube.com/watch?v=J7NFL-eOxiQ';
      final python = Platform.environment['VOLNAYA_TEST_PYTHON']!;
      final project = Platform.environment['VOLNAYA_TEST_PROJECT']!;
      final selector = AndroidStreamSelector(
        (url, client) async {
          final result = await Process.run(python, [
            '$project/integration_test/fixtures/android_resolve.py',
            url,
            client,
          ]);
          expect(result.exitCode, 0, reason: result.stderr.toString());
          final data =
              jsonDecode(result.stdout as String) as Map<String, dynamic>;
          return AudioSource(
            data['url'] as String,
            headers: Map<String, String>.from(data['headers'] as Map),
            client: client,
          );
        },
        (source) => source.client == 'default'
            ? Future.value(403)
            : probeAudioStream(source),
      );
      final selected = await selector.resolve(page);
      expect(selected.client, 'android');
      final player = Playback(PluginAudioBackend(useProxy: true));
      await player.backend.setVolume(0);
      await player.play({'id': 'J7NFL-eOxiQ'}, () async => selected);
      for (
        var i = 0;
        i < 200 &&
            player.position < const Duration(seconds: 1) &&
            player.error == null;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(player.error, isNull);
      expect(player.position, greaterThan(Duration.zero));
      player.dispose();
    },
    skip:
        Platform.environment['VOLNAYA_TEST_PYTHON'] == null ||
        Platform.environment['VOLNAYA_TEST_PROJECT'] == null,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
