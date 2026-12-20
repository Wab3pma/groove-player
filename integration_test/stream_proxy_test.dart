import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:volnaya/audio_source.dart';
import 'package:volnaya/core.dart';
import 'package:volnaya/playback.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  testWidgets(
    'relay plays and seeks a real YouTube audio stream',
    (tester) async {
      const page = 'https://www.youtube.com/watch?v=J7NFL-eOxiQ';
      final extracted = await Extractor.resolve(page);
      if (Platform.isAndroid) {
        debugPrint('Selected Android client: ${extracted.client}');
      }
      final stream = AudioSource(extracted.url, headers: extracted.headers);
      final player = Playback(PluginAudioBackend(useProxy: true));
      await player.backend.setVolume(0);
      await player.play({'id': 'J7NFL-eOxiQ', 'url': page}, () async => stream);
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
      expect(player.duration, greaterThan(const Duration(seconds: 30)));
      final target = player.duration ~/ 2;
      await player.backend.seek(target);
      for (
        var i = 0;
        i < 200 && player.position < target && player.error == null;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(player.error, isNull);
      expect(
        player.position.inSeconds,
        inInclusiveRange(target.inSeconds, target.inSeconds + 15),
      );
      player.dispose();
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
  testWidgets('player reports upstream HTTP refusal', (tester) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.statusCode = HttpStatus.forbidden;
      await request.response.close();
    });
    final player = Playback(PluginAudioBackend(useProxy: true));
    try {
      await player.play(
        {'id': 'test'},
        () async =>
            AudioSource('http://127.0.0.1:${server.port}/blocked?secret=token'),
      );
      for (var i = 0; i < 100 && player.error == null; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(player.error, contains('HTTP 403'));
      expect(player.error, isNot(contains('token')));
      expect(player.playing, isFalse);
    } finally {
      player.dispose();
      await server.close(force: true);
    }
  });
}
