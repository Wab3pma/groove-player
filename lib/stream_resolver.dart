import 'dart:async';
import 'audio_source.dart';

typedef ExtractStream = Future<AudioSource> Function(String url);

/// Short-lived cache: media URLs are signed and must not be stored as tracks.
class StreamResolver {
  StreamResolver(this.extract, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;
  final ExtractStream extract;
  final DateTime Function() _clock;
  final Map<String, _Resolved> _cache = {};
  final Map<String, Future<AudioSource>> _inFlight = {};

  bool isFresh(String url) {
    final cached = _cache[url];
    return cached != null && _clock().isBefore(cached.expires);
  }

  Future<AudioSource> resolve(String url) {
    final cached = _cache[url];
    if (cached != null && _clock().isBefore(cached.expires)) {
      return Future.value(cached.source);
    }
    final existing = _inFlight[url];
    if (existing != null) return existing;
    final pending = _fetch(url);
    _inFlight[url] = pending;
    pending.then(
      (_) {
        _inFlight.remove(url);
      },
      onError: (Object _, StackTrace __) {
        _inFlight.remove(url);
      },
    );
    return pending;
  }

  Future<AudioSource> _fetch(String url) async {
    final stream = await extract(url);
    if (stream.url.isEmpty) throw StateError('Не удалось получить аудиопоток');
    var expires = _clock().add(const Duration(minutes: 3));
    final unixExpiry = int.tryParse(
      Uri.tryParse(stream.url)?.queryParameters['expire'] ?? '',
    );
    if (unixExpiry != null) {
      final signedExpiry = DateTime.fromMillisecondsSinceEpoch(
        unixExpiry * 1000,
      ).subtract(const Duration(minutes: 1));
      if (signedExpiry.isBefore(expires)) expires = signedExpiry;
    }
    if (expires.isAfter(_clock())) {
      if (_cache.length >= 8) _cache.remove(_cache.keys.first);
      _cache[url] = _Resolved(stream, expires);
    }
    return stream;
  }

  void invalidate(String url) => _cache.remove(url);
}

class _Resolved {
  const _Resolved(this.source, this.expires);
  final AudioSource source;
  final DateTime expires;
}
