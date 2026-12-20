import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:volnaya/stream_resolver.dart';
import 'package:volnaya/audio_source.dart';

void main() {
  test('concurrent requests share extraction and reuse the result', () async {
    var calls = 0;
    final result = Completer<AudioSource>();
    final cache = StreamResolver((_) {
      calls++;
      return result.future;
    });
    final one = cache.resolve('track');
    final two = cache.resolve('track');
    expect(calls, 1);
    result.complete(
      AudioSource(
        'https://media.example/audio',
        headers: {'User-Agent': 'test'},
      ),
    );
    expect(await one, await two);
    expect((await cache.resolve('track')).url, 'https://media.example/audio');
    expect((await cache.resolve('track')).headers['User-Agent'], 'test');
    expect(calls, 1);
  });
  test('expires cache, honors signed expiry and retries failures', () async {
    var now = DateTime.utc(2026, 1, 1);
    var calls = 0;
    final cache = StreamResolver((_) async {
      calls++;
      if (calls == 1) throw StateError('temporary');
      final expiry =
          now.add(const Duration(seconds: 90)).millisecondsSinceEpoch ~/ 1000;
      return AudioSource('https://media.example/audio?expire=$expiry');
    }, clock: () => now);
    await expectLater(cache.resolve('track'), throwsStateError);
    await cache.resolve('track');
    expect(cache.isFresh('track'), true);
    now = now.add(const Duration(seconds: 31));
    expect(cache.isFresh('track'), false);
    await cache.resolve('track');
    expect(calls, 3);
  });
}
