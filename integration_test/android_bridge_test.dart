import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:volnaya/core.dart';
import 'package:volnaya/audio_source.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Android bridge supports simultaneous search and stream resolution',
    (tester) async {
      final results = await Future.wait<Object>([
        Extractor.searchPage('Rick Astley'),
        Extractor.resolve('https://www.youtube.com/watch?v=dQw4w9WgXcQ'),
        Extractor.resolve('https://www.youtube.com/watch?v=a70nIMRxfWg'),
      ]);
      expect((results.first as SearchPage).tracks, isNotEmpty);
      for (final value in results.skip(1)) {
        final uri = Uri.parse((value as AudioSource).url);
        expect(uri.scheme, 'https');
        expect(uri.host, isNotEmpty);
        expect(value.headers['User-Agent'], isNotEmpty);
      }
      final repeat = await Extractor.searchPage('Rick Astley');
      expect(repeat.tracks, isNotEmpty);
    },
    skip: !Platform.isAndroid,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
