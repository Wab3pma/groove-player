import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'audio_source.dart';

/// Relays one selected stream through the system TLS stack for Android mpv.
/// Only a random, per-source loopback URL is exposed; callers cannot choose
/// an arbitrary upstream URL or supply headers to the relay.
class AudioProxy {
  HttpServer? _server;
  Future<HttpServer>? _starting;
  final HttpClient _client = HttpClient()
    ..autoUncompress = false
    ..connectionTimeout = const Duration(seconds: 15);
  final Map<String, AudioSource> _sources = {};
  String? lastError;

  Future<String> open(AudioSource source) async {
    final uri = Uri.parse(source.url);
    if (uri.scheme != 'https' &&
        !(uri.scheme == 'http' &&
            (uri.host == '127.0.0.1' || uri.host == 'localhost'))) {
      throw const FormatException('Неподдерживаемый адрес аудиопотока');
    }
    final server = _server ?? await (_starting ??= _start());
    final random = Random.secure();
    final token = base64Url
        .encode(List.generate(24, (_) => random.nextInt(256)))
        .replaceAll('=', '');
    if (_sources.length >= 4) _sources.remove(_sources.keys.first);
    _sources[token] = source;
    lastError = null;
    return 'http://127.0.0.1:${server.port}/$token';
  }

  Future<HttpServer> _start() async {
    try {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen(_handle);
      _server = server;
      return server;
    } finally {
      _starting = null;
    }
  }

  Future<void> _handle(HttpRequest request) async {
    final source =
        _sources[request.uri.pathSegments.length == 1
            ? request.uri.pathSegments.first
            : ''];
    if (source == null ||
        (request.method != 'GET' && request.method != 'HEAD')) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    var streaming = false;
    try {
      final outgoing = await _client.openUrl(
        request.method,
        Uri.parse(source.url),
      );
      for (final entry in source.headers.entries) {
        final key = entry.key.toLowerCase();
        if (!{
          'host',
          'range',
          'connection',
          'content-length',
          'accept-encoding',
        }.contains(key)) {
          outgoing.headers.set(entry.key, entry.value);
        }
      }
      outgoing.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      final range = request.headers.value(HttpHeaders.rangeHeader);
      if (range != null) outgoing.headers.set(HttpHeaders.rangeHeader, range);
      final upstream = await outgoing.close().timeout(
        const Duration(seconds: 25),
      );
      request.response.statusCode = upstream.statusCode;
      if (upstream.statusCode >= 400) {
        lastError = 'Сервер аудио ответил HTTP ${upstream.statusCode}';
      }
      for (final name in [
        HttpHeaders.contentTypeHeader,
        HttpHeaders.contentLengthHeader,
        HttpHeaders.contentRangeHeader,
        HttpHeaders.acceptRangesHeader,
      ]) {
        final value = upstream.headers.value(name);
        if (value != null) request.response.headers.set(name, value);
      }
      streaming = true;
      if (request.method == 'GET') {
        await request.response.addStream(upstream);
      } else {
        await upstream.drain<void>();
      }
      await request.response.close();
    } catch (e) {
      if (!streaming) {
        lastError =
            'Не удалось соединиться с сервером аудио (${e.runtimeType})';
      }
      try {
        request.response.statusCode = HttpStatus.badGateway;
        await request.response.close();
      } catch (_) {
        // The player may have cancelled the request when switching tracks.
      }
    }
  }

  Future<void> close() async {
    _sources.clear();
    if (_starting != null) await _starting;
    await _server?.close(force: true);
    _server = null;
    _client.close(force: true);
  }
}
