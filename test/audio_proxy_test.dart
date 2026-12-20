import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:volnaya/audio_proxy.dart';
import 'package:volnaya/audio_source.dart';

void main() {
  test(
    'relay preserves headers and byte ranges, rejects unknown paths',
    () async {
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final requests = <HttpRequest>[];
      upstream.listen((request) async {
        requests.add(request);
        request.response.statusCode = HttpStatus.partialContent;
        request.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes 2-4/10',
        );
        request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
        request.response.add(utf8.encode('234'));
        await request.response.close();
      });
      final proxy = AudioProxy();
      final client = HttpClient();
      try {
        final local = await proxy.open(
          AudioSource(
            'http://127.0.0.1:${upstream.port}/audio',
            headers: {'User-Agent': 'source-agent', 'X-Test': 'source-header'},
          ),
        );
        final request = await client.getUrl(Uri.parse(local));
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=2-4');
        final response = await request.close();
        expect(response.statusCode, HttpStatus.partialContent);
        expect(
          response.headers.value(HttpHeaders.contentRangeHeader),
          'bytes 2-4/10',
        );
        expect(await utf8.decoder.bind(response).join(), '234');
        expect(
          requests.single.headers.value(HttpHeaders.rangeHeader),
          'bytes=2-4',
        );
        expect(
          requests.single.headers.value(HttpHeaders.userAgentHeader),
          'source-agent',
        );
        expect(requests.single.headers.value('X-Test'), 'source-header');
        final invalid = await client.getUrl(
          Uri.parse(local).replace(path: '/wrong'),
        );
        expect((await invalid.close()).statusCode, HttpStatus.notFound);
        expect(requests, hasLength(1));
      } finally {
        client.close(force: true);
        await proxy.close();
        await upstream.close(force: true);
      }
    },
  );

  test(
    'relay reports upstream refusal without disclosing the signed URL',
    () async {
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      upstream.listen((request) async {
        request.response.statusCode = HttpStatus.forbidden;
        await request.response.close();
      });
      final proxy = AudioProxy();
      final client = HttpClient();
      try {
        final local = await proxy.open(
          AudioSource('http://127.0.0.1:${upstream.port}/audio?secret=token'),
        );
        final request = await client.getUrl(Uri.parse(local));
        final response = await request.close();
        expect(response.statusCode, HttpStatus.forbidden);
        await response.drain<void>();
        expect(proxy.lastError, 'Сервер аудио ответил HTTP 403');
        expect(proxy.lastError, isNot(contains('token')));
      } finally {
        client.close(force: true);
        await proxy.close();
        await upstream.close(force: true);
      }
    },
  );
}
