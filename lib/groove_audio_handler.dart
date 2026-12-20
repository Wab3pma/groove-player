import 'dart:async';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'playback.dart';
import 'play_queue.dart';

/// Connects the existing player and queue to Android's media session.
class GrooveAudioHandler extends BaseAudioHandler {
  Playback? _player;
  PlayQueue? _playQueue;
  AudioSession? _session;
  StreamSubscription<AudioInterruptionEvent>? _interruptions;
  StreamSubscription<void>? _noisy;
  String? _itemKey;
  bool _resumeAfterInterruption = false;

  Future<void> configureSession() async {
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());
    _session = session;
    _interruptions = session.interruptionEventStream.listen((event) {
      if (event.begin) {
        _resumeAfterInterruption = _player?.playing ?? false;
        if (_resumeAfterInterruption) unawaited(pause());
      } else if (_resumeAfterInterruption &&
          event.type != AudioInterruptionType.unknown) {
        _resumeAfterInterruption = false;
        unawaited(play());
      }
    });
    _noisy = session.becomingNoisyEventStream.listen((_) => unawaited(pause()));
  }

  Future<void> activate() async {
    await _session?.setActive(true);
  }

  void attach(Playback player, PlayQueue queue) {
    detach();
    _player = player;
    _playQueue = queue;
    player.addListener(_publish);
    queue.addListener(_publish);
    _publish();
  }

  void detach() {
    _player?.removeListener(_publish);
    _playQueue?.removeListener(_publish);
    _player = null;
    _playQueue = null;
    _itemKey = null;
    mediaItem.add(null);
    playbackState.add(PlaybackState());
  }

  void _publish() {
    final player = _player;
    final queue = _playQueue;
    if (player == null || queue == null) return;
    final track = player.current;
    if (track == null) {
      if (_itemKey != null) mediaItem.add(null);
      _itemKey = null;
    } else {
      final key =
          '${track['id']}|${track['title']}|${track['artist']}|${track['thumbnail']}|${player.duration.inSeconds}';
      if (_itemKey != key) {
        _itemKey = key;
        final image = Uri.tryParse('${track['thumbnail'] ?? ''}');
        mediaItem.add(
          MediaItem(
            id: '${track['id'] ?? ''}',
            title: '${track['title'] ?? 'Без названия'}',
            artist: '${track['artist'] ?? ''}',
            duration: player.duration > Duration.zero ? player.duration : null,
            artUri: image?.scheme == 'https' ? image : null,
          ),
        );
      }
    }
    final processing = track == null
        ? AudioProcessingState.idle
        : player.error != null
        ? AudioProcessingState.error
        : player.loading
        ? AudioProcessingState.loading
        : AudioProcessingState.ready;
    final old = playbackState.value;
    final positionChanged =
        (old.position - player.position).abs() > const Duration(seconds: 2);
    if (old.processingState == processing &&
        old.playing == player.playing &&
        old.queueIndex == (queue.hasCurrent ? queue.index : null) &&
        !positionChanged) {
      return;
    }
    playbackState.add(
      PlaybackState(
        processingState: processing,
        playing: player.playing,
        controls: [
          MediaControl.skipToPrevious,
          player.playing ? MediaControl.pause : MediaControl.play,
          MediaControl.skipToNext,
        ],
        androidCompactActionIndices: const [0, 1, 2],
        systemActions: const {MediaAction.seek},
        updatePosition: player.position,
        queueIndex: queue.hasCurrent ? queue.index : null,
        errorMessage: player.error,
      ),
    );
  }

  @override
  Future<void> play() async {
    if (_player?.current == null) return;
    await activate();
    if (!(_player?.playing ?? false)) await _player?.toggle();
  }

  @override
  Future<void> pause() async {
    if (_player?.playing ?? false) await _player?.toggle();
  }

  @override
  Future<void> seek(Duration position) async {
    final player = _player;
    if (player != null &&
        player.canSeek &&
        player.duration.inMilliseconds > 0) {
      await player.endSeek(
        position.inMilliseconds / player.duration.inMilliseconds,
      );
    }
  }

  @override
  Future<void> skipToNext() async => _playQueue?.next();
  @override
  Future<void> skipToPrevious() async => _playQueue?.previous();

  @override
  Future<void> stop() async {
    await _player?.clear();
    await _session?.setActive(false);
    await super.stop();
  }

  Future<void> close() async {
    detach();
    await _interruptions?.cancel();
    await _noisy?.cancel();
  }
}
