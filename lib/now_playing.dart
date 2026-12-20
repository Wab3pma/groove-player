import 'dart:async';
import 'package:flutter/material.dart';
import 'groove_theme.dart';
import 'playback.dart';
import 'play_queue.dart';
import 'radio_source.dart';

class NowPlayingPage extends StatefulWidget {
  const NowPlayingPage({
    super.key,
    required this.playback,
    required this.queue,
    required this.isLiked,
    required this.onLike,
    required this.onAddToPlaylist,
    required this.onOpenQueue,
    this.fetchLyrics,
  });
  final Playback playback;
  final PlayQueue queue;
  final bool Function(Map<String, dynamic>) isLiked;
  final Future<void> Function(Map<String, dynamic>) onLike;
  final Future<void> Function(Map<String, dynamic>) onAddToPlaylist;
  final VoidCallback onOpenQueue;
  final Future<Map<String, dynamic>> Function(String id)? fetchLyrics;

  @override
  State<NowPlayingPage> createState() => _NowPlayingPageState();
}

class _NowPlayingPageState extends State<NowPlayingPage> {
  final Map<String, Map<String, dynamic>> _cache = {};
  final PageController _pages = PageController();
  final ScrollController _lyricsScroll = ScrollController();
  final GlobalKey _lyricsViewport = GlobalKey();
  List<Map<String, dynamic>> _lines = [];
  List<GlobalKey> _lineKeys = [];
  int _page = 0, _activeLine = -1;
  DateTime? _lastManualScroll;
  String? _trackKey, _lyrics, _source;
  bool _loading = false, _failed = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    widget.playback.addListener(_onPlayback);
    _loadForCurrent();
  }

  void _onPlayback() {
    if (!mounted) return;
    final track = widget.playback.current;
    final key = track == null ? null : '${track['id'] ?? ''}';
    if (key != _trackKey) {
      _loadForCurrent();
      return;
    }
    _updateActiveLine();
  }

  void _updateActiveLine() {
    var active = -1;
    final position = widget.playback.position.inMilliseconds;
    for (var i = 0; i < _lines.length; i++) {
      if ((_lines[i]['startMs'] as int) > position) break;
      active = i;
    }
    if (active == _activeLine) return;
    _activeLine = active;
    if (_page == 1) _scrollToActive();
  }

  void _scrollToActive() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _page != 1 ||
          _activeLine < 0 ||
          _activeLine >= _lineKeys.length ||
          !_lyricsScroll.hasClients) {
        return;
      }
      if (_lastManualScroll != null &&
          DateTime.now().difference(_lastManualScroll!) <
              const Duration(seconds: 5)) {
        return;
      }
      final line = _lineKeys[_activeLine].currentContext?.findRenderObject();
      final viewport = _lyricsViewport.currentContext?.findRenderObject();
      if (line is! RenderBox || viewport is! RenderBox || !line.attached) {
        return;
      }
      final delta = line.localToGlobal(Offset.zero, ancestor: viewport).dy;
      final target = (_lyricsScroll.offset + delta - viewport.size.height * .35)
          .clamp(0.0, _lyricsScroll.position.maxScrollExtent);
      _lyricsScroll.animateTo(
        target,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _loadForCurrent() async {
    final track = widget.playback.current;
    final key = track == null ? null : '${track['id'] ?? ''}';
    final videoId = track == null ? null : RadioSource.youtubeId(track);
    final generation = ++_generation;
    _trackKey = key;
    _lyrics = null;
    _source = null;
    _lines = [];
    _lineKeys = [];
    _activeLine = -1;
    _failed = false;
    _loading = videoId != null;
    if (mounted) setState(() {});
    if (videoId == null) return;
    try {
      final cached = _cache[videoId];
      final data =
          cached ??
          await (widget.fetchLyrics?.call(videoId) ??
              RadioSource.request({
                'action': 'lyrics',
                'id': videoId,
                'title': track?['title'],
                'artist': track?['artist'],
                'duration':
                    track?['duration'] ?? widget.playback.duration.inSeconds,
              }));
      if (!mounted || generation != _generation) return;
      _cache[videoId] = data;
      setState(() {
        _lyrics = data['lyrics'] is String ? data['lyrics'] as String : null;
        _source = data['source'] is String ? data['source'] as String : null;
        final rawLines = data['lines'];
        _lines = rawLines is List
            ? rawLines
                  .whereType<Map>()
                  .where(
                    (line) =>
                        line['startMs'] is num &&
                        (line['startMs'] as num) >= 0 &&
                        line['text'] is String &&
                        (line['text'] as String).trim().isNotEmpty,
                  )
                  .map(
                    (line) => <String, dynamic>{
                      'startMs': (line['startMs'] as num).round(),
                      'text': line['text'],
                    },
                  )
                  .toList()
            : [];
        _lines.sort(
          (a, b) => (a['startMs'] as int).compareTo(b['startMs'] as int),
        );
        _lineKeys = List.generate(_lines.length, (_) => GlobalKey());
        _updateActiveLine();
        _loading = false;
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  @override
  void dispose() {
    _generation++;
    widget.playback.removeListener(_onPlayback);
    _pages.dispose();
    _lyricsScroll.dispose();
    super.dispose();
  }

  String _time(Duration d) {
    final seconds = d.inSeconds.clamp(0, 999999);
    final hours = seconds ~/ 3600;
    final minutes = (seconds ~/ 60) % 60;
    final rest = seconds % 60;
    return hours > 0
        ? '$hours:${minutes.toString().padLeft(2, '0')}:${rest.toString().padLeft(2, '0')}'
        : '$minutes:${rest.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: bg,
    body: Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xff54263d), Color(0xff281825), Color(0xff160d15)],
          stops: [0, .45, 1],
        ),
      ),
      child: SafeArea(
        child: AnimatedBuilder(
          animation: Listenable.merge([widget.playback, widget.queue]),
          builder: (context, _) {
            final track = widget.playback.current;
            if (track == null) {
              return Center(
                child: TextButton(
                  onPressed: () => Navigator.maybePop(context),
                  child: const Text('Закрыть'),
                ),
              );
            }
            return LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 850;
                return Column(
                  children: [
                    Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: wide ? 32 : 12,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          IconButton(
                            tooltip: 'Свернуть плеер',
                            onPressed: () => Navigator.maybePop(context),
                            icon: const Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 30,
                            ),
                          ),
                          const Expanded(
                            child: Column(
                              children: [
                                Text(
                                  'GROOVE',
                                  style: TextStyle(
                                    fontSize: 10,
                                    letterSpacing: 2.3,
                                    fontWeight: FontWeight.w900,
                                    color: accent,
                                  ),
                                ),
                                Text(
                                  'СЕЙЧАС ИГРАЕТ',
                                  style: TextStyle(
                                    fontSize: 10,
                                    letterSpacing: 1.4,
                                    color: muted,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'Добавить в плейлист',
                            onPressed: () => widget.onAddToPlaylist(track),
                            icon: const Icon(Icons.playlist_add_rounded),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: SingleChildScrollView(
                        padding: EdgeInsets.fromLTRB(
                          wide ? 34 : (constraints.maxWidth < 320 ? 8 : 24),
                          16,
                          wide ? 34 : (constraints.maxWidth < 320 ? 8 : 24),
                          38,
                        ),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(maxWidth: 520),
                            child: _playerContent(track, wide: wide),
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
    ),
  );

  Widget _playerContent(Map<String, dynamic> track, {required bool wide}) {
    final player = widget.playback;
    final queue = widget.queue;
    final image = Uri.tryParse('${track['thumbnail'] ?? ''}');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: wide ? 400 : 340),
            child: AspectRatio(
              aspectRatio: 1,
              child: Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(24),
                  color: sunsetPurple,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: .32),
                      blurRadius: 38,
                      offset: const Offset(0, 20),
                    ),
                  ],
                ),
                child: PageView(
                  controller: _pages,
                  onPageChanged: (index) {
                    setState(() => _page = index);
                    if (index == 1) _scrollToActive();
                  },
                  children: [
                    image != null && image.scheme == 'https'
                        ? Image.network(
                            image.toString(),
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => const Icon(
                              Icons.graphic_eq_rounded,
                              size: 90,
                              color: accent,
                            ),
                          )
                        : const Icon(
                            Icons.graphic_eq_rounded,
                            size: 90,
                            color: accent,
                          ),
                    _lyricsCard(),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            TextButton(
              onPressed: () => _pages.animateToPage(
                0,
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeOut,
              ),
              child: Text(
                'Обложка',
                style: TextStyle(color: _page == 0 ? accent : muted),
              ),
            ),
            TextButton(
              onPressed: () => _pages.animateToPage(
                1,
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeOut,
              ),
              child: Text(
                'Текст',
                style: TextStyle(color: _page == 1 ? accent : muted),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${track['title'] ?? 'Без названия'}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 25,
                      height: 1.15,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    '${track['artist'] ?? ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      color: muted,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Нравится',
              onPressed: () async {
                await widget.onLike(track);
                if (mounted) setState(() {});
              },
              icon: Icon(
                widget.isLiked(track)
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                color: widget.isLiked(track) ? sunsetPink : ink,
                size: 27,
              ),
            ),
          ],
        ),
        if (player.error != null) ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xff682c3e),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                const Icon(Icons.error_outline_rounded, color: ink, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    player.error!,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: ink,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Повторить воспроизведение',
                  onPressed: player.loading ? null : player.toggle,
                  icon: const Icon(Icons.refresh_rounded, color: accent),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 18),
        SliderTheme(
          data: const SliderThemeData(
            trackHeight: 3,
            thumbShape: RoundSliderThumbShape(enabledThumbRadius: 6),
            overlayShape: RoundSliderOverlayShape(overlayRadius: 16),
            activeTrackColor: accent,
            inactiveTrackColor: Color(0xff7b5969),
            thumbColor: accent,
          ),
          child: Slider(
            value: player.duration.inMilliseconds <= 0
                ? 0
                : (player.position.inMilliseconds /
                          player.duration.inMilliseconds)
                      .clamp(0.0, 1.0),
            onChangeStart: player.canSeek ? (_) => player.beginSeek() : null,
            onChanged: player.canSeek ? player.previewSeek : null,
            onChangeEnd: player.canSeek ? player.endSeek : null,
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              _time(player.position),
              style: const TextStyle(color: muted, fontSize: 11),
            ),
            Text(
              _time(player.duration),
              style: const TextStyle(color: muted, fontSize: 11),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            IconButton(
              tooltip: 'Случайный порядок',
              onPressed: queue.toggleShuffle,
              icon: Icon(
                Icons.shuffle_rounded,
                color: queue.shuffle ? accent : muted,
              ),
            ),
            IconButton(
              tooltip: 'Предыдущий трек',
              onPressed: queue.hasPrevious ? queue.previous : null,
              icon: const Icon(Icons.skip_previous_rounded, size: 34),
            ),
            SizedBox(
              width: 68,
              height: 68,
              child: IconButton.filled(
                tooltip: player.playing ? 'Пауза' : 'Воспроизвести',
                onPressed: player.loading ? null : player.toggle,
                style: IconButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: bg,
                  disabledBackgroundColor: panelLight,
                ),
                icon: player.loading
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: accent,
                        ),
                      )
                    : Icon(
                        player.playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        size: 38,
                      ),
              ),
            ),
            IconButton(
              tooltip: 'Следующий трек',
              onPressed: queue.hasNext ? queue.next : null,
              icon: const Icon(Icons.skip_next_rounded, size: 34),
            ),
            IconButton(
              tooltip: 'Повтор',
              onPressed: queue.cycleRepeat,
              icon: Icon(
                queue.repeat == QueueRepeat.one
                    ? Icons.repeat_one_rounded
                    : Icons.repeat_rounded,
                color: queue.repeat == QueueRepeat.off ? muted : accent,
              ),
            ),
          ],
        ),
        const SizedBox(height: 15),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: widget.onOpenQueue,
            icon: const Icon(Icons.queue_music_rounded),
            label: const Text('Очередь'),
          ),
        ),
      ],
    );
  }

  Widget _lyricsCard() => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(24),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(22),
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xff8a3550), Color(0xff5c294b), Color(0xff3d253e)],
      ),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Row(
          children: [
            Icon(Icons.lyrics_outlined, color: accent, size: 22),
            SizedBox(width: 10),
            Text(
              'ТЕКСТ ПЕСНИ',
              style: TextStyle(
                fontSize: 12,
                letterSpacing: 1.5,
                fontWeight: FontWeight.w900,
                color: accent,
              ),
            ),
          ],
        ),
        const SizedBox(height: 22),
        if (_loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Center(child: CircularProgressIndicator(color: accent)),
          )
        else if (_failed) ...[
          const Text(
            'Не удалось загрузить текст',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: _loadForCurrent,
            child: const Text('Попробовать снова'),
          ),
        ] else if (_lyrics == null || _lyrics!.trim().isEmpty)
          const Text(
            'Для этого трека текст пока недоступен.',
            style: TextStyle(fontSize: 16, color: ink, height: 1.5),
          )
        else ...[
          Text(
            '${_source ?? ''} · ${_lines.isEmpty ? 'Без синхронизации' : 'Синхронизировано'}',
            style: const TextStyle(fontSize: 11, color: Color(0xffffc8d1)),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: SizedBox(
              key: _lyricsViewport,
              child: NotificationListener<ScrollStartNotification>(
                onNotification: (notification) {
                  if (notification.dragDetails != null) {
                    _lastManualScroll = DateTime.now();
                  }
                  return false;
                },
                child: SingleChildScrollView(
                  controller: _lyricsScroll,
                  child: _lines.isEmpty
                      ? SelectableText(
                          _lyrics!,
                          style: const TextStyle(
                            fontSize: 18,
                            height: 1.55,
                            fontWeight: FontWeight.w800,
                            color: ink,
                          ),
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (var i = 0; i < _lines.length; i++)
                              Padding(
                                key: _lineKeys[i],
                                padding: const EdgeInsets.only(bottom: 14),
                                child: Text(
                                  _lines[i]['text'] as String,
                                  style: TextStyle(
                                    fontSize: 19,
                                    height: 1.35,
                                    fontWeight: FontWeight.w900,
                                    color: i == _activeLine
                                        ? ink
                                        : ink.withValues(alpha: .48),
                                  ),
                                ),
                              ),
                          ],
                        ),
                ),
              ),
            ),
          ),
        ],
      ],
    ),
  );
}
