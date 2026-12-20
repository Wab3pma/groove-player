import 'dart:io';
import 'audio_source.dart';

typedef AndroidStreamFetch =
    Future<AudioSource> Function(String url, String client);
typedef AudioStreamProbe = Future<int> Function(AudioSource source);

/// Selects a stream which the same network stack used by Android playback can open.
class AndroidStreamSelector {
  AndroidStreamSelector(this.fetch, this.probe);
  final AndroidStreamFetch fetch;
  final AudioStreamProbe probe;
  String? _preferred;

  Future<AudioSource> resolve(String url) async {
    final clients = <String>{
      if (_preferred != null) _preferred!,
      'default',
      'android',
      'ios',
      'mweb',
    };
    final statuses = <int>{};
    for (final client in clients) {
      AudioSource source;
      try {
        source = await fetch(url, client);
      } catch (_) {
        continue;
      }
      int status;
      try {
        status = await probe(source);
      } catch (_) {
        // A network failure is not evidence that another YouTube client will work.
        throw StateError('Не удалось проверить соединение с сервером аудио');
      }
      if (status == HttpStatus.ok || status == HttpStatus.partialContent) {
        _preferred = client;
        return AudioSource(source.url, headers: source.headers, client: client);
      }
      statuses.add(status);
      if (status != HttpStatus.forbidden &&
          status != HttpStatus.notFound &&
          status != HttpStatus.gone) {
        throw StateError('Сервер аудио ответил HTTP $status');
      }
    }
    final reason = statuses.isEmpty ? '' : ' (HTTP ${statuses.join(', ')})';
    throw StateError('YouTube не предоставил доступный поток$reason');
  }
}

Future<int> probeAudioStream(
  AudioSource source, {
  bool allowLoopback = false,
}) async {
  final uri = Uri.parse(source.url);
  final localTest =
      allowLoopback && uri.scheme == 'http' && uri.host == '127.0.0.1';
  if ((uri.scheme != 'https' && !localTest) || uri.host.isEmpty) {
    throw const FormatException('Неподдерживаемый адрес аудиопотока');
  }
  final client = HttpClient()
    ..autoUncompress = false
    ..connectionTimeout = const Duration(seconds: 12);
  try {
    Future<({int status, int? total})> check(String range) async {
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 15));
      for (final entry in source.headers.entries) {
        if (!{
          'host',
          'range',
          'connection',
          'content-length',
          'accept-encoding',
        }.contains(entry.key.toLowerCase())) {
          request.headers.set(entry.key, entry.value);
        }
      }
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      request.headers.set(HttpHeaders.rangeHeader, range);
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      final status = response.statusCode;
      final contentRange = response.headers.value(
        HttpHeaders.contentRangeHeader,
      );
      final rangeTotal = contentRange == null
          ? null
          : int.tryParse(contentRange.split('/').last);
      final length = response.contentLength;
      final total =
          rangeTotal ??
          (status == HttpStatus.ok && length >= 0 ? length : null);
      await response.listen((_) {}).cancel();
      return (status: status, total: total);
    }

    // An open-ended range matches mpv's initial request. YouTube can allow
    // bytes=0-0 while refusing the actual stream and later byte ranges.
    final first = await check('bytes=0-');
    if (first.status != HttpStatus.ok &&
        first.status != HttpStatus.partialContent) {
      return first.status;
    }
    final total = first.total;
    if (total != null && total <= 2) return first.status;
    if (total == null) return (await check('bytes=-2')).status;
    final offset = total ~/ 2;
    return (await check('bytes=$offset-${offset + 1}')).status;
  } finally {
    client.close(force: true);
  }
}
