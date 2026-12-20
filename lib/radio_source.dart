import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'native_process.dart';

class RadioBatch {
  const RadioBatch(this.tracks, {this.strategy = 'multi_seed', this.warning});
  final List<Map<String, dynamic>> tracks;
  final String strategy;
  final String? warning;
}

class RadioSource {
  static const _channel = MethodChannel('volnaya/ytdlp');
  static final _videoId = RegExp(r'^[A-Za-z0-9_-]{11}$');

  static String? youtubeId(Map<String, dynamic> track) {
    final id = track['id'];
    final uri = Uri.tryParse('${track['url'] ?? ''}');
    if (id is! String ||
        !_videoId.hasMatch(id) ||
        uri == null ||
        uri.scheme != 'https') {
      return null;
    }
    final host = uri.host.toLowerCase();
    final isYouTube =
        host == 'youtu.be' ||
        host == 'youtube.com' ||
        host.endsWith('.youtube.com');
    if (!isYouTube) return null;
    final urlId = host == 'youtu.be'
        ? uri.pathSegments.firstOrNull
        : uri.queryParameters['v'];
    return urlId == id ? id : null;
  }

  static Future<RadioBatch> fetch(
    List<String> seeds,
    List<String>? playlist,
  ) async {
    final parsed = await request({
      'seeds': seeds,
      if (playlist != null) 'playlist': playlist,
    });
    if (parsed['tracks'] is! List) {
      throw FormatException('Некорректный ответ радио');
    }
    final tracks = (parsed['tracks'] as List)
        .whereType<Map>()
        .map((v) => Map<String, dynamic>.from(v))
        .where((t) => youtubeId(t) != null && t['title'] is String)
        .toList();
    return RadioBatch(
      tracks,
      strategy: parsed['strategy'] is String
          ? parsed['strategy'] as String
          : 'multi_seed',
      warning: parsed['warning'] is String ? parsed['warning'] as String : null,
    );
  }

  static Future<Map<String, dynamic>> request(
    Map<String, dynamic> input,
  ) async {
    final payload = jsonEncode(input);
    String response;
    if (Platform.isAndroid) {
      response =
          await _channel.invokeMethod<String>('radio', {'value': payload}) ??
          '';
    } else if (Platform.isWindows) {
      final executable = File(
        '${File(Platform.resolvedExecutable).parent.path}\\volnaya-radio.exe',
      );
      if (!await executable.exists()) {
        throw StateError('Не найден volnaya-radio.exe рядом с приложением');
      }
      final process = await NativeProcess.start(executable.path, const []);
      process.stdin.write(payload);
      await process.stdin.close();
      final stdout = process.stdout.transform(utf8.decoder).join();
      final stderr = process.stderr.transform(utf8.decoder).join();
      final int code;
      try {
        code = await process.exitCode.timeout(const Duration(seconds: 120));
      } catch (_) {
        process.kill();
        rethrow;
      }
      response = await stdout;
      final error = await stderr;
      if (code != 0) {
        try {
          throw StateError('${(jsonDecode(error) as Map)['error']}');
        } on FormatException {
          throw StateError(
            error.trim().isEmpty ? 'Не удалось получить радио' : error.trim(),
          );
        }
      }
    } else {
      throw UnsupportedError('Радио поддерживается на Windows и Android');
    }
    final parsed = jsonDecode(response);
    if (parsed is! Map<String, dynamic>) {
      throw FormatException('Некорректный ответ сервиса');
    }
    return parsed;
  }
}
