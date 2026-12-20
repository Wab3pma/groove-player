import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'audio_source.dart';
import 'android_stream_selector.dart';
import 'native_process.dart';

/// Prefer an existing Groove library, otherwise keep using the legacy one.
Future<Directory> selectDataDirectory(
  Directory preferred,
  Directory legacy,
) async {
  final separator = Platform.pathSeparator;
  if (await File('${preferred.path}${separator}library.json').exists()) {
    return preferred;
  }
  if (await File('${legacy.path}${separator}library.json').exists()) {
    return legacy;
  }
  return preferred;
}

Future<Directory> applicationDataDirectory() async {
  final preferred = await getApplicationSupportDirectory();
  if (!Platform.isWindows) return preferred;
  final legacy = Directory(
    '${preferred.parent.path}${Platform.pathSeparator}volnaya',
  );
  return selectDataDirectory(preferred, legacy);
}

class Vault {
  static final _cipher = AesGcm.with256bits();
  static final _kdf = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: 210000,
    bits: 256,
  );
  static List<int> _random(int count) {
    final r = Random.secure();
    return List.generate(count, (_) => r.nextInt(256));
  }

  static Future<String> seal(Map<String, dynamic> data, String password) async {
    if (password.length < 10) {
      throw Exception('Пароль должен содержать не менее 10 символов');
    }
    final salt = _random(16), nonce = _random(12);
    final key = await _kdf.deriveKey(
      secretKey: SecretKey(utf8.encode(password)),
      nonce: salt,
    );
    final box = await _cipher.encrypt(
      utf8.encode(jsonEncode(data)),
      secretKey: key,
      nonce: nonce,
    );
    return jsonEncode({
      'format': 'volnaya-v1',
      'salt': base64Encode(salt),
      'nonce': base64Encode(nonce),
      'data': base64Encode(box.cipherText),
      'mac': base64Encode(box.mac.bytes),
    });
  }

  static Future<Map<String, dynamic>> open(String text, String password) async {
    final data = await _openData(text, password);
    if (data['version'] != 1 ||
        data['likes'] is! List ||
        data['subscriptions'] is! List ||
        data['playlists'] is! List) {
      throw FormatException('Повреждённая медиатека');
    }
    return data;
  }

  static Future<Map<String, dynamic>> _openData(
    String text,
    String password,
  ) async {
    final envelope = jsonDecode(text) as Map<String, dynamic>;
    if (envelope['format'] != 'volnaya-v1') {
      throw FormatException('Неизвестный формат');
    }
    final salt = base64Decode(envelope['salt'] as String),
        nonce = base64Decode(envelope['nonce'] as String);
    if (salt.length != 16 || nonce.length != 12) {
      throw FormatException('Повреждённый файл');
    }
    final key = await _kdf.deriveKey(
      secretKey: SecretKey(utf8.encode(password)),
      nonce: salt,
    );
    final plain = await _cipher.decrypt(
      SecretBox(
        base64Decode(envelope['data'] as String),
        nonce: nonce,
        mac: Mac(base64Decode(envelope['mac'] as String)),
      ),
      secretKey: key,
    );
    final data = jsonDecode(utf8.decode(plain));
    if (data is! Map<String, dynamic>) {
      throw FormatException('Повреждённая копия');
    }
    return data;
  }
}

/// A playlist share contains only portable metadata and never local downloads.
class PlaylistTransfer {
  static const _trackFields = [
    'id',
    'url',
    'title',
    'artist',
    'thumbnail',
    'duration',
    'artistId',
    'channelUrl',
  ];

  static Map<String, dynamic> _validatedPlaylist(dynamic value) {
    if (value is! Map ||
        value['name'] is! String ||
        (value['name'] as String).trim().isEmpty ||
        value['tracks'] is! List) {
      throw FormatException('Некорректный плейлист');
    }
    final tracks = <Map<String, dynamic>>[];
    for (final track in value['tracks'] as List) {
      if (track is! Map ||
          track['id'] is! String ||
          (track['id'] as String).isEmpty ||
          track['url'] is! String ||
          (track['url'] as String).isEmpty) {
        throw FormatException('Некорректный трек в плейлисте');
      }
      final uri = Uri.tryParse(track['url'] as String);
      if (uri == null ||
          !['http', 'https'].contains(uri.scheme) ||
          uri.host.isEmpty) {
        throw FormatException('У трека нет доступной сетевой ссылки');
      }
      final copy = <String, dynamic>{};
      for (final field in _trackFields) {
        final item = track[field];
        if (item == null) continue;
        if (field == 'duration' ? item is! num : item is! String) {
          throw FormatException('Некорректные данные трека');
        }
        copy[field] = item;
      }
      tracks.add(copy);
    }
    return {'name': (value['name'] as String).trim(), 'tracks': tracks};
  }

  static Future<String> seal(
    Map<String, dynamic> playlist,
    String password,
  ) async => Vault.seal({
    'type': 'groove-playlist',
    'version': 1,
    'playlist': _validatedPlaylist(playlist),
  }, password);

  static Future<Map<String, dynamic>> open(String text, String password) async {
    final data = await Vault._openData(text, password);
    if (data['type'] != 'groove-playlist' || data['version'] != 1) {
      throw FormatException('Это не копия плейлиста Groove');
    }
    return _validatedPlaylist(data['playlist']);
  }
}

class Library {
  Library({Directory? directory}) : _directory = directory;
  final Directory? _directory;
  List<Map<String, dynamic>> likes = [], subscriptions = [], playlists = [];
  Map<String, String> downloads = {};
  Map<String, Map<String, dynamic>> downloadTracks = {};
  late File _file;
  Future<void> _pendingSave = Future.value();
  Future<void> load() async {
    final dir = _directory ?? await applicationDataDirectory();
    _file = File('${dir.path}${Platform.pathSeparator}library.json');
    if (!await _file.exists()) return;
    final m = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
    likes = _maps(m['likes']);
    subscriptions = _maps(m['subscriptions']);
    playlists = _maps(m['playlists']);
    downloads = Map<String, String>.from(m['downloads'] ?? {});
    final storedTracks = m['downloadTracks'];
    if (storedTracks is Map) {
      for (final entry in storedTracks.entries) {
        if (entry.key is String && entry.value is Map) {
          downloadTracks[entry.key as String] = Map<String, dynamic>.from(
            entry.value as Map,
          );
        }
      }
    }
    for (final track in likes) {
      if (track['id'] is String && downloads.containsKey(track['id'])) {
        downloadTracks.putIfAbsent(track['id'] as String, () => Map.of(track));
      }
    }
  }

  static List<Map<String, dynamic>> _maps(dynamic v) => (v as List? ?? [])
      .map((e) => Map<String, dynamic>.from(e as Map))
      .toList();
  Map<String, dynamic> snapshot() => {
    'version': 1,
    'likes': likes,
    'subscriptions': subscriptions,
    'playlists': playlists,
  };
  void restore(Map<String, dynamic> data) {
    final l = _maps(data['likes']),
        s = _maps(data['subscriptions']),
        p = _maps(data['playlists']);
    for (final t in l) {
      if (t['id'] is! String || t['url'] is! String) {
        throw FormatException('Некорректный трек');
      }
    }
    for (final x in s) {
      if (x['name'] is! String) throw FormatException('Некорректная подписка');
    }
    for (final x in p) {
      if (x['name'] is! String || x['tracks'] is! List) {
        throw FormatException('Некорректный плейлист');
      }
      for (final t in x['tracks']) {
        if (t is! Map || t['id'] is! String || t['url'] is! String) {
          throw FormatException('Некорректный трек');
        }
      }
    }
    likes = l;
    subscriptions = s;
    playlists = p;
  }

  Future<void> save() {
    final contents = jsonEncode({
      ...snapshot(),
      'downloads': downloads,
      'downloadTracks': downloadTracks,
    });
    final next = _pendingSave.catchError((_) {}).then((_) async {
      await _file.parent.create(recursive: true);
      final tmp = File('${_file.path}.tmp');
      await tmp.writeAsString(contents, flush: true);
      await tmp.rename(_file.path);
    });
    _pendingSave = next;
    return next;
  }
}

class SearchPage {
  const SearchPage(this.tracks, this.hasMore);
  final List<Map<String, dynamic>> tracks;
  final bool hasMore;
}

class Extractor {
  static const _channel = MethodChannel('volnaya/ytdlp');
  static final _androidSelector = AndroidStreamSelector(
    _resolveAndroidClient,
    probeAudioStream,
  );
  static Future<dynamic> _run(
    String action,
    String value, [
    String? directory,
    int start = 1,
    int pageSize = 20,
    String? client,
  ]) async {
    if (Platform.isAndroid) {
      return jsonDecode(
        await _channel.invokeMethod<String>(action, {
              'value': value,
              'directory': directory,
              'start': start,
              'pageSize': pageSize,
              'client': client,
            }) ??
            'null',
      );
    }
    if (!Platform.isWindows) {
      throw UnsupportedError('Поддерживаются Android и Windows');
    }
    final bundled = File(
      '${File(Platform.resolvedExecutable).parent.path}\\yt-dlp.exe',
    );
    final executable = await bundled.exists() ? bundled.path : 'yt-dlp';
    final args = <String>[
      '--no-playlist',
      '--no-warnings',
      '--no-config',
      '--encoding',
      'utf-8',
    ];
    if (action == 'search') {
      args.addAll([
        '--dump-single-json',
        '--flat-playlist',
        '--playlist-items',
        '$start:${start + pageSize - 1}',
        '--',
        value.startsWith('http') ? value : 'ytsearchall:$value',
      ]);
      args.remove('--no-playlist');
    }
    if (action == 'resolve') {
      args.addAll([
        '--socket-timeout',
        '12',
        '--retries',
        '1',
        '--extractor-retries',
        '1',
        '-f',
        'bestaudio[ext=m4a]/bestaudio/best',
        '--get-url',
        '--',
        value,
      ]);
    }
    if (action == 'download') {
      args.addAll([
        '-f',
        'bestaudio[ext=m4a]/bestaudio/best',
        '--no-part',
        '-o',
        '$directory/%(id)s.%(ext)s',
        '--print',
        'after_move:filepath',
        '--',
        value,
      ]);
    }
    final process = await NativeProcess.start(executable, args);
    final outputFuture = process.stdout.transform(utf8.decoder).join();
    final errorFuture = process.stderr.transform(utf8.decoder).join();
    final code = await process.exitCode;
    final output = (await outputFuture).trim();
    final error = (await errorFuture).trim();
    if (code != 0) {
      throw Exception(
        error.isEmpty ? 'yt-dlp завершился с ошибкой ($code)' : error,
      );
    }
    if (action == 'search') return jsonDecode(output);
    return output.split('\n').last.trim();
  }

  static Future<SearchPage> searchPage(
    String value, {
    int start = 1,
    int pageSize = 20,
  }) async {
    final data =
        await _run('search', value, null, start, pageSize)
            as Map<String, dynamic>;
    final isCollection = data['entries'] is List;
    final entries = isCollection
        ? data['entries'] as List
        : (start == 1 ? [data] : []);
    final tracks = entries.whereType<Map>().where((e) => e['id'] != null).map((
      e,
    ) {
      final id = '${e['id']}';
      final candidate = '${e['webpage_url'] ?? e['url'] ?? ''}';
      final thumbnails = e['thumbnails'];
      String thumbnail = '${e['thumbnail'] ?? ''}';
      if (thumbnail.isEmpty && thumbnails is List && thumbnails.isNotEmpty) {
        final last = thumbnails.last;
        if (last is Map && last['url'] is String) thumbnail = last['url'];
      }
      if (thumbnail.isEmpty && RegExp(r'^[a-zA-Z0-9_-]{11}$').hasMatch(id)) {
        thumbnail = 'https://i.ytimg.com/vi/$id/mqdefault.jpg';
      }
      return <String, dynamic>{
        'id': id,
        'title': '${e['title'] ?? id}',
        'artist':
            '${e['channel'] ?? e['uploader'] ?? 'Неизвестный исполнитель'}',
        'url': candidate.startsWith('http')
            ? candidate
            : 'https://www.youtube.com/watch?v=$id',
        'channelUrl': '${e['channel_url'] ?? e['uploader_url'] ?? ''}',
        if ('${e['channel_id'] ?? e['uploader_id'] ?? ''}'.startsWith('UC'))
          'artistId': '${e['channel_id'] ?? e['uploader_id']}',
        'thumbnail': thumbnail,
        if (e['duration'] is num) 'duration': e['duration'],
      };
    }).toList();
    return SearchPage(tracks, isCollection && entries.length >= pageSize);
  }

  static Future<AudioSource> resolve(String url) async {
    if (Platform.isAndroid) return _androidSelector.resolve(url);
    final data = await _run('resolve', url);
    if (data is String) return AudioSource(data);
    return _parseAudioSource(data);
  }

  static Future<AudioSource> _resolveAndroidClient(
    String url,
    String client,
  ) async {
    final data = await _run('resolve', url, null, 1, 20, client);
    return _parseAudioSource(data);
  }

  static AudioSource _parseAudioSource(dynamic data) {
    if (data is! Map || data['url'] is! String) {
      throw StateError('Не удалось получить адрес аудиопотока');
    }
    final headers = <String, String>{};
    final rawHeaders = data['headers'];
    if (rawHeaders is Map) {
      for (final entry in rawHeaders.entries) {
        if (entry.key is String && entry.value is String) {
          headers[entry.key as String] = entry.value as String;
        }
      }
    }
    return AudioSource(data['url'] as String, headers: headers);
  }

  static Future<String> download(String url) async {
    final base = await applicationDataDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}audio');
    await dir.create(recursive: true);
    final client = Platform.isAndroid
        ? (await _androidSelector.resolve(url)).client
        : null;
    return (await _run('download', url, dir.path, 1, 20, client)).toString();
  }
}
