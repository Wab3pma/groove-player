import 'dart:async';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'playback.dart';

enum QueueRepeat { off, all, one }

typedef Track = Map<String, dynamic>;

/// A session queue. Its order is independent of saved playlists.
class PlayQueue extends ChangeNotifier {
  PlayQueue(this.playback, this.startTrack, {Random? random})
    : _random = random ?? Random() {
    playback.onCompleted = () {
      unawaited(next(automatic: true));
    };
  }
  final Playback playback;
  final Future<void> Function(Track) startTrack;
  final Random _random;
  final List<Track> _tracks = [];
  List<Track> get tracks => List.unmodifiable(_tracks);
  int index = -1;
  int sessionRevision = 0;
  bool shuffle = false;
  bool waitingAtEnd = false;
  QueueRepeat repeat = QueueRepeat.off;
  bool get hasCurrent => index >= 0 && index < _tracks.length;
  bool get hasNext =>
      hasCurrent &&
      (index + 1 < _tracks.length ||
          (repeat == QueueRepeat.all && _tracks.isNotEmpty));
  bool get hasPrevious =>
      hasCurrent &&
      (index > 0 || playback.position > const Duration(seconds: 3));

  Future<void> start(List<Track> source, int selected) async {
    if (selected < 0 || selected >= source.length) return;
    sessionRevision++;
    waitingAtEnd = false;
    _tracks
      ..clear()
      ..addAll(source.map((e) => Map<String, dynamic>.of(e)));
    index = selected;
    notifyListeners();
    await startTrack(_tracks[index]);
  }

  void appendAll(List<Track> items) {
    if (!hasCurrent || items.isEmpty) return;
    final resume = waitingAtEnd;
    _tracks.addAll(items.map((track) => Map<String, dynamic>.of(track)));
    notifyListeners();
    if (resume) unawaited(next(automatic: true));
  }

  Future<void> playAt(int selected) async {
    if (selected < 0 || selected >= _tracks.length) return;
    index = selected;
    waitingAtEnd = false;
    notifyListeners();
    await startTrack(_tracks[index]);
  }

  Future<void> add(Track track, {bool next = false}) async {
    final copy = Map<String, dynamic>.of(track);
    if (!hasCurrent) {
      await start([copy], 0);
      return;
    }
    if (next) {
      _tracks.insert(index + 1, copy);
    } else {
      _tracks.add(copy);
    }
    notifyListeners();
  }

  Future<void> removeAt(int position) async {
    if (position < 0 || position >= _tracks.length) return;
    final wasCurrent = position == index;
    _tracks.removeAt(position);
    if (wasCurrent) {
      waitingAtEnd = false;
      index = _tracks.isEmpty ? -1 : min(position, _tracks.length - 1);
    } else if (position < index) {
      index--;
    }
    notifyListeners();
    if (wasCurrent) {
      if (hasCurrent) {
        await startTrack(_tracks[index]);
      } else {
        await playback.clear();
      }
    }
  }

  void clearUpcoming() {
    if (!hasCurrent || index == _tracks.length - 1) return;
    _tracks.removeRange(index + 1, _tracks.length);
    notifyListeners();
  }

  void reorder(int oldIndex, int newIndex) {
    if (oldIndex < 0 ||
        oldIndex >= _tracks.length ||
        newIndex < 0 ||
        newIndex > _tracks.length) {
      return;
    }
    final currentTrack = hasCurrent ? _tracks[index] : null;
    if (newIndex > oldIndex) newIndex--;
    final track = _tracks.removeAt(oldIndex);
    _tracks.insert(newIndex, track);
    if (currentTrack != null) {
      index = _tracks.indexWhere((t) => identical(t, currentTrack));
    }
    notifyListeners();
  }

  void toggleShuffle() {
    shuffle = !shuffle;
    notifyListeners();
  }

  void cycleRepeat() {
    repeat = QueueRepeat.values[(repeat.index + 1) % QueueRepeat.values.length];
    notifyListeners();
  }

  Future<void> next({bool automatic = false}) async {
    if (!hasCurrent) return;
    if (automatic && repeat == QueueRepeat.one) {
      await startTrack(_tracks[index]);
      return;
    }
    var nextIndex = index + 1;
    if (nextIndex >= _tracks.length) {
      if (repeat != QueueRepeat.all || _tracks.isEmpty) {
        if (automatic) {
          waitingAtEnd = true;
          notifyListeners();
        }
        return;
      }
      nextIndex = 0;
    } else if (shuffle && nextIndex < _tracks.length - 1) {
      final chosen = nextIndex + _random.nextInt(_tracks.length - nextIndex);
      final item = _tracks.removeAt(chosen);
      _tracks.insert(nextIndex, item);
    }
    await playAt(nextIndex);
  }

  Future<void> previous() async {
    if (!hasCurrent) return;
    if (playback.position > const Duration(seconds: 3)) {
      await playback.restart();
      return;
    }
    if (index > 0) await playAt(index - 1);
  }

  @override
  void dispose() {
    playback.onCompleted = null;
    super.dispose();
  }
}
