import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'audio_source.dart';
import 'audio_proxy.dart';

abstract interface class AudioBackend {
  Stream<Duration> get positions;
  Stream<Duration> get durations;
  Stream<bool> get states;
  Stream<String> get errors;
  Stream<void> get completions;
  Future<void> play(AudioSource source, {required bool local});
  Future<void> pause();
  Future<void> resume();
  Future<void> stop();
  Future<void> seek(Duration position);
  Future<Duration?> getDuration();
  Future<Duration?> getPosition();
  Future<void> setVolume(double volume);
  Future<void> setRepeat(bool repeat);
  Future<void> dispose();
}

class PluginAudioBackend implements AudioBackend {
  PluginAudioBackend({bool? useProxy})
    : _proxy = (useProxy ?? Platform.isAndroid) ? AudioProxy() : null;
  final Player _player = Player();
  final AudioProxy? _proxy;
  @override
  Stream<Duration> get positions => _player.stream.position;
  @override
  Stream<Duration> get durations => _player.stream.duration;
  @override
  Stream<bool> get states => _player.stream.playing;
  @override
  Stream<String> get errors => _player.stream.error.map(
    (error) =>
        _proxy?.lastError ??
        (error.startsWith('Failed to open')
            ? 'Не удалось открыть аудиопоток'
            : error),
  );
  @override
  Stream<void> get completions =>
      _player.stream.completed.where((value) => value).map((_) {});
  @override
  Future<void> play(AudioSource source, {required bool local}) async {
    final useProxy = !local && _proxy != null;
    final uri = local
        ? Uri.file(source.url).toString()
        : useProxy
        ? await _proxy.open(source)
        : source.url;
    await _player.open(
      Media(uri, httpHeaders: local || useProxy ? null : source.headers),
    );
  }

  @override
  Future<void> pause() => _player.pause();
  @override
  Future<void> resume() => _player.play();
  @override
  Future<void> stop() => _player.stop();
  @override
  Future<void> seek(Duration position) => _player.seek(position);
  @override
  Future<Duration?> getDuration() async => _player.state.duration;
  @override
  Future<Duration?> getPosition() async => _player.state.position;
  @override
  Future<void> setVolume(double volume) => _player.setVolume(volume * 100);
  @override
  Future<void> setRepeat(bool repeat) =>
      _player.setPlaylistMode(repeat ? PlaylistMode.single : PlaylistMode.none);
  @override
  Future<void> dispose() async {
    await _player.dispose();
    await _proxy?.close();
  }
}

class Playback extends ChangeNotifier {
  Playback(this.backend) {
    _subscriptions.add(
      backend.positions.listen((value) {
        if (!_dragging && !_seeking) {
          position = value;
          notifyListeners();
        }
      }, onError: _handleError),
    );
    _subscriptions.add(
      backend.durations.listen((value) {
        if (value > Duration.zero) {
          duration = value;
          notifyListeners();
        }
      }, onError: _handleError),
    );
    _subscriptions.add(
      backend.states.listen((value) {
        playing = value;
        notifyListeners();
      }, onError: _handleError),
    );
    _subscriptions.add(
      backend.errors.listen(_handleError, onError: _handleError),
    );
    _subscriptions.add(
      backend.completions.listen((_) {
        if (!_disposed && !loading) onCompleted?.call();
      }, onError: _handleError),
    );
  }
  final AudioBackend backend;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  Map<String, dynamic>? current;
  Duration position = Duration.zero, duration = Duration.zero;
  bool playing = false;
  bool loading = false, repeat = false, _dragging = false, _seeking = false;
  double volume = 1;
  String? error;
  Future<AudioSource> Function()? _lastResolve;
  String? _lastLocalPath;
  bool _sourceReady = false;
  VoidCallback? onCompleted;
  int _generation = 0;
  bool _disposed = false;
  bool get canSeek =>
      current != null &&
      !loading &&
      _sourceReady &&
      error == null &&
      duration > Duration.zero;
  void _handleError(Object error) {
    this.error = '$error';
    playing = false;
    _sourceReady = false;
    if (!_disposed) notifyListeners();
  }

  Future<void> play(
    Map<String, dynamic> track,
    Future<AudioSource> Function() resolve, {
    String? localPath,
  }) async {
    final generation = ++_generation;
    current = track;
    _lastResolve = resolve;
    _lastLocalPath = localPath;
    _sourceReady = false;
    playing = false;
    position = Duration.zero;
    duration = Duration.zero;
    _dragging = false;
    _seeking = false;
    loading = true;
    error = null;
    notifyListeners();
    try {
      await backend.stop();
      if (generation != _generation || _disposed) return;
      final local = localPath != null && await File(localPath).exists();
      final source = local ? AudioSource(localPath) : await resolve();
      if (generation != _generation || _disposed) return;
      await backend.play(source, local: local);
      if (generation != _generation || _disposed) return;
      if (error != null) return;
      _sourceReady = true;
      final measured = await backend.getDuration();
      if (generation != _generation || _disposed) return;
      if (measured != null && measured > Duration.zero) duration = measured;
      // Some streaming backends report duration later. Use yt-dlp's metadata
      // as a temporary fallback, but never overwrite an observed duration.
      if (duration == Duration.zero && track['duration'] is num) {
        duration = Duration(
          milliseconds: ((track['duration'] as num) * 1000).round(),
        );
      }
    } catch (e) {
      if (generation == _generation) {
        error = '$e';
        playing = false;
        _sourceReady = false;
      }
    } finally {
      if (generation == _generation && !_disposed) {
        loading = false;
        notifyListeners();
      }
    }
  }

  Future<void> toggle() async {
    try {
      if (!_sourceReady && current != null && _lastResolve != null) {
        await play(current!, _lastResolve!, localPath: _lastLocalPath);
        return;
      }
      if (playing) {
        await backend.pause();
      } else {
        await backend.resume();
      }
    } catch (e) {
      _handleError(e);
    }
  }

  void beginSeek() {
    if (canSeek) _dragging = true;
  }

  void previewSeek(double fraction) {
    if (!canSeek) return;
    _dragging = true;
    position = Duration(
      milliseconds: (duration.inMilliseconds * fraction.clamp(0.0, 1.0))
          .round(),
    );
    notifyListeners();
  }

  Future<void> endSeek(double fraction) async {
    if (!canSeek) {
      _dragging = false;
      return;
    }
    final target = Duration(
      milliseconds: (duration.inMilliseconds * fraction.clamp(0.0, 1.0))
          .round(),
    );
    _seeking = true;
    _dragging = false;
    position = target;
    notifyListeners();
    try {
      await backend.seek(target);
    } catch (e) {
      _handleError(e);
    } finally {
      _seeking = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> restart() async {
    position = Duration.zero;
    notifyListeners();
    try {
      await backend.seek(Duration.zero);
    } catch (e) {
      _handleError(e);
    }
  }

  Future<void> clear() async {
    _generation++;
    current = null;
    _lastResolve = null;
    _lastLocalPath = null;
    _sourceReady = false;
    loading = false;
    position = Duration.zero;
    duration = Duration.zero;
    _dragging = false;
    _seeking = false;
    notifyListeners();
    try {
      await backend.stop();
    } catch (e) {
      _handleError(e);
    }
  }

  Future<void> changeVolume(double value) async {
    volume = value.clamp(0.0, 1.0);
    notifyListeners();
    try {
      await backend.setVolume(volume);
    } catch (e) {
      _handleError(e);
    }
  }

  Future<void> toggleRepeat() async {
    final next = !repeat;
    try {
      await backend.setRepeat(next);
      repeat = next;
      notifyListeners();
    } catch (e) {
      _handleError(e);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    for (final s in _subscriptions) {
      s.cancel();
    }
    backend.dispose();
    super.dispose();
  }
}
