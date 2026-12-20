import 'radio_source.dart';

class ArtistSource {
  static String? channelId(Map<String, dynamic> value) {
    final candidate = value['artistId'] ?? value['id'];
    if (candidate is String &&
        RegExp(r'^UC[A-Za-z0-9_-]{22}$').hasMatch(candidate)) {
      return candidate;
    }
    final uri = Uri.tryParse('${value['channelUrl'] ?? value['url'] ?? ''}');
    if (uri == null ||
        (uri.host != 'youtube.com' && !uri.host.endsWith('.youtube.com'))) {
      return null;
    }
    final segments = uri.pathSegments;
    if (segments.length >= 2 &&
        segments[0] == 'channel' &&
        RegExp(r'^UC[A-Za-z0-9_-]{22}$').hasMatch(segments[1])) {
      return segments[1];
    }
    return null;
  }

  static Future<List<Map<String, dynamic>>> find(String name) async {
    final response = await RadioSource.request({
      'action': 'find_artists',
      'name': name,
    });
    if (response['artists'] is! List) {
      throw FormatException('Некорректный ответ поиска исполнителей');
    }
    return (response['artists'] as List)
        .whereType<Map>()
        .map((x) => Map<String, dynamic>.from(x))
        .where((x) => channelId(x) != null && x['name'] is String)
        .toList();
  }

  static Future<Map<String, dynamic>> artist(String id) async =>
      RadioSource.request({'action': 'artist', 'id': id});
  static Future<Map<String, dynamic>> album(String id) async =>
      RadioSource.request({'action': 'album', 'id': id});
  static Future<Map<String, dynamic>> songs(String id) async =>
      RadioSource.request({'action': 'artist_songs', 'id': id});
  static Future<Map<String, dynamic>> releases(
    String id,
    String params,
    String kind,
  ) async => RadioSource.request({
    'action': 'artist_releases',
    'id': id,
    'params': params,
    'kind': kind,
  });
}
