import 'package:flutter_test/flutter_test.dart';
import 'package:volnaya/audio_source.dart';
import 'package:volnaya/groove_audio_handler.dart';
import 'package:volnaya/playback.dart';
import 'package:volnaya/play_queue.dart';
import 'playback_test.dart' show FakeBackend;

class SessionBackend extends FakeBackend {
  int pauses = 0;
  @override
  Future<void> pause() async {
    pauses++;
    stateEvents.add(false);
  }
}

void main() {
  test(
    'media session exposes current track and routes controls to the same queue',
    () async {
      final backend = SessionBackend()..playCompleter.complete();
      final player = Playback(backend);
      final queue = PlayQueue(
        player,
        (track) => player.play(
          track,
          () async => AudioSource('https://example.com/audio'),
        ),
      );
      final handler = GrooveAudioHandler()..attach(player, queue);
      final tracks = [
        {'id': 'one', 'title': 'Первый', 'artist': 'Автор', 'duration': 100},
        {'id': 'two', 'title': 'Второй', 'artist': 'Автор', 'duration': 100},
      ];
      await queue.start(tracks, 0);
      backend.stateEvents.add(true);
      expect(handler.mediaItem.value?.title, 'Первый');
      expect(handler.playbackState.value.playing, isTrue);
      await handler.seek(const Duration(seconds: 50));
      expect(backend.seeks.last, const Duration(seconds: 50));
      await handler.pause();
      expect(backend.pauses, 1);
      expect(handler.playbackState.value.playing, isFalse);
      await handler.skipToNext();
      expect(handler.mediaItem.value?.title, 'Второй');
      await handler.close();
      queue.dispose();
      player.dispose();
    },
  );
}
