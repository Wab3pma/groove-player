import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:volnaya/android_stream_selector.dart';
import 'package:volnaya/audio_source.dart';

void main() {
  test(
    '403 falls back and the working client is preferred for the next track',
    () async {
      final attempts = <String>[];
      final selector = AndroidStreamSelector((url, client) async {
        attempts.add(client);
        return AudioSource(
          'https://example.com/$client',
          headers: {'X-Client': client},
        );
      }, (source) async => source.headers['X-Client'] == 'default' ? 403 : 206);
      final first = await selector.resolve('track-one');
      expect(first.client, 'android');
      expect(attempts, ['default', 'android']);
      attempts.clear();
      final second = await selector.resolve('track-two');
      expect(second.client, 'android');
      expect(attempts, ['android']);
    },
  );

  test('reports rejection after exhausting available clients', () async {
    final attempts = <String>[];
    final selector = AndroidStreamSelector((url, client) async {
      attempts.add(client);
      if (client == 'ios') throw StateError('unavailable');
      return AudioSource('https://example.com/secret');
    }, (_) async => 403);
    await expectLater(
      selector.resolve('track'),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          allOf(contains('HTTP 403'), isNot(contains('secret'))),
        ),
      ),
    );
    expect(attempts, ['default', 'android', 'ios', 'mweb']);
  });

  test('network errors do not cause repeated extractions', () async {
    var calls = 0;
    final selector = AndroidStreamSelector((url, client) async {
      calls++;
      return AudioSource('https://example.com/stream');
    }, (_) async => throw Exception('offline'));
    await expectLater(selector.resolve('track'), throwsStateError);
    expect(calls, 1);
  });

  for (final failure in ['opening', 'seeking', 'none']) {
    test('probe checks real opening and seek ranges: $failure', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final ranges = <String>[];
      server.listen((request) async {
        final range = request.headers.value(HttpHeaders.rangeHeader) ?? '';
        ranges.add(range);
        final reject =
            (failure == 'opening' && range == 'bytes=0-') ||
            (failure == 'seeking' && range == 'bytes=512-513');
        request.response.statusCode = reject ? 403 : 206;
        if (!reject) {
          final first = range == 'bytes=0-';
          request.response.headers.set(
            HttpHeaders.contentRangeHeader,
            first ? 'bytes 0-1023/1024' : 'bytes 512-513/1024',
          );
          request.response.add(List.filled(first ? 1024 : 2, 1));
        }
        await request.response.close();
      });
      try {
        final source = AudioSource('http://127.0.0.1:${server.port}/audio');
        final status = await probeAudioStream(source, allowLoopback: true);
        expect(status, failure == 'none' ? 206 : 403);
        expect(ranges.first, 'bytes=0-');
        if (failure != 'opening') expect(ranges, ['bytes=0-', 'bytes=512-513']);
      } finally {
        await server.close(force: true);
      }
    });
  }
}
