import 'dart:async';
import 'package:flutter/foundation.dart';
import 'play_queue.dart';
import 'radio_source.dart';

typedef RadioFetch =
    Future<RadioBatch> Function(List<String> ids, List<String>? playlist);

/// A radio session supplements the current queue but never alters saved lists.
class RadioStation extends ChangeNotifier {
  RadioStation(this.queue, this.fetch) {
    queue.addListener(_queueChanged);
  }
  final PlayQueue queue;
  final RadioFetch fetch;
  bool active = false, loading = false, exhausted = false, _disposed = false;
  String? error, label, warning;
  String strategy = 'multi_seed';
  int _generation = 0, _queueRevision = -1;
  final Set<String> _seen = {};
  List<String> _seeds = [];

  List<Track> _selectSeeds(List<Track> tracks) {
    final valid = <Track>[], ids = <String>{};
    for (final t in tracks) {
      final id = RadioSource.youtubeId(t);
      if (id != null && ids.add(id)) valid.add(t);
    }
    if (valid.length <= 3) return valid;
    return [valid.first, valid[valid.length ~/ 2], valid.last];
  }

  Future<void> start(
    List<Track> tracks, {
    required String title,
    bool fromPlaylist = false,
  }) async {
    final selected = _selectSeeds(tracks);
    if (selected.isEmpty) {
      error = 'Радио работает с треками YouTube';
      notifyListeners();
      return;
    }
    final generation = ++_generation, revision = queue.sessionRevision;
    loading = true;
    error = null;
    exhausted = false;
    notifyListeners();
    final seeds = selected.map((t) => RadioSource.youtubeId(t)!).toList();
    try {
      final idsForPlaylist = tracks
          .map(RadioSource.youtubeId)
          .whereType<String>()
          .toList();
      final canUsePlaylist =
          fromPlaylist &&
          idsForPlaylist.length == tracks.length &&
          idsForPlaylist.length > 1;
      final batch = await fetch(seeds, canUsePlaylist ? idsForPlaylist : null);
      if (_disposed || generation != _generation) return;
      if (queue.sessionRevision != revision) {
        loading = false;
        notifyListeners();
        return;
      }
      final ids = <String>{...seeds};
      final unique = batch.tracks
          .where((t) {
            final id = RadioSource.youtubeId(t);
            return id != null && ids.add(id);
          })
          .take(30)
          .toList();
      if (unique.isEmpty) {
        throw StateError('YouTube Music не предложил подходящих треков');
      }
      active = true;
      label = title;
      strategy = batch.strategy;
      warning = fromPlaylist && idsForPlaylist.length != tracks.length
          ? 'Часть треков не из YouTube; использована выборка'
          : batch.warning;
      _seeds = seeds;
      _seen
        ..clear()
        ..addAll(ids);
      _queueRevision = queue.sessionRevision + 1;
      await queue.start([selected.first, ...unique], 0);
    } catch (e) {
      if (!_disposed && generation == _generation) error = '$e';
    } finally {
      if (!_disposed && generation == _generation) {
        loading = false;
        notifyListeners();
      }
    }
  }

  void _queueChanged() {
    if (_disposed || !active) return;
    if (queue.sessionRevision != _queueRevision || !queue.hasCurrent) {
      stop();
      return;
    }
    if (!loading && !exhausted && queue.tracks.length - queue.index - 1 <= 4) {
      scheduleMicrotask(() {
        if (!_disposed) refill();
      });
    }
  }

  Future<void> refill() async {
    if (!active || loading || _disposed || !queue.hasCurrent) return;
    final generation = _generation;
    final current = RadioSource.youtubeId(queue.tracks[queue.index]);
    final seeds = <String>{
      if (current != null) current,
      ..._seeds,
    }.take(3).toList();
    loading = true;
    error = null;
    exhausted = false;
    notifyListeners();
    try {
      final candidates = (await fetch(seeds, null)).tracks;
      if (_disposed ||
          generation != _generation ||
          !active ||
          queue.sessionRevision != _queueRevision) {
        return;
      }
      final existing = queue.tracks
          .map((track) => RadioSource.youtubeId(track))
          .whereType<String>()
          .toSet();
      final unique = <Track>[];
      for (final track in candidates) {
        final id = RadioSource.youtubeId(track);
        if (id != null && !existing.contains(id) && _seen.add(id)) {
          existing.add(id);
          unique.add(track);
        }
        if (unique.length == 30) break;
      }
      if (unique.isEmpty) {
        exhausted = true;
        error = 'Новых рекомендаций пока нет';
      } else {
        queue.appendAll(unique);
      }
    } catch (e) {
      if (!_disposed && generation == _generation) {
        exhausted = true;
        error = '$e';
      }
    } finally {
      if (!_disposed && generation == _generation) {
        loading = false;
        notifyListeners();
      }
    }
  }

  void stop() {
    _generation++;
    active = false;
    loading = false;
    exhausted = false;
    error = null;
    label = null;
    warning = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    queue.removeListener(_queueChanged);
    super.dispose();
  }
}
