import 'dart:io';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:audio_service/audio_service.dart';
import 'core.dart';
import 'playback.dart';
import 'play_queue.dart';
import 'paged_search.dart';
import 'radio_source.dart';
import 'radio_station.dart';
import 'stream_resolver.dart';
import 'artist_source.dart';
import 'groove_theme.dart';
import 'groove_audio_handler.dart';
import 'now_playing.dart';
import 'download_batch.dart';

GrooveAudioHandler? grooveAudioHandler;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  if (Platform.isAndroid) {
    try {
      grooveAudioHandler = await AudioService.init(
        builder: () => GrooveAudioHandler(),
        config: const AudioServiceConfig(
          androidNotificationChannelId: 'com.example.volnaya.playback',
          androidNotificationChannelName: 'Groove · воспроизведение',
          androidNotificationIcon: 'drawable/ic_stat_groove',
          notificationColor: Color(0xffec4342),
          androidStopForegroundOnPause: false,
        ),
      );
      await grooveAudioHandler!.configureSession();
    } catch (e) {
      debugPrint('Media session initialization failed: $e');
    }
  }
  runApp(const Groove());
}

class Groove extends StatelessWidget {
  const Groove({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Groove',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      brightness: Brightness.dark,
      scaffoldBackgroundColor: bg,
      colorScheme: const ColorScheme.dark(
        primary: accent,
        surface: panel,
        onSurface: ink,
      ),
      fontFamily: 'Nunito',
      useMaterial3: true,
      snackBarTheme: SnackBarThemeData(
        backgroundColor: panelLight,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: panelLight,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: panelLight,
        hintStyle: const TextStyle(color: muted),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
      ),
    ),
    home: const Home(),
  );
}

class Home extends StatefulWidget {
  const Home({super.key, this.libraryDirectory});
  final Directory? libraryDirectory;
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  late final library = Library(directory: widget.libraryDirectory);
  final playback = Playback(PluginAudioBackend());
  final streams = StreamResolver(Extractor.resolve);
  late final PlayQueue queue;
  late final RadioStation radio;
  late final DownloadBatch downloads;
  final query = TextEditingController();
  final focus = FocusNode();
  final searchSession = PagedSearch(
    (term, start) => Extractor.searchPage(term, start: start),
  );
  List<Map<String, dynamic>> get results => searchSession.results;
  bool get searchLoading => searchSession.loading;
  bool get hasMore => searchSession.hasMore;
  String? get lastSearch => searchSession.query;
  String? get searchError => searchSession.error;
  bool ready = false, busy = false;
  String? problem;
  String? _statusMessage;
  Timer? _statusTimer;
  int page = 0;
  String? _prefetchedUrl;
  DateTime? _prefetchAttempt;
  bool _prefetching = false;
  int _artistGeneration = 0, _profileOrigin = 4, _albumReturn = 6;
  bool _artistLoading = false;
  String? _artistError;
  Map<String, dynamic>? _artistProfile, _albumProfile;
  Map<String, dynamic>? _artistCatalog;
  String _catalogKind = 'songs';
  List<Map<String, dynamic>> _recommendations = [];
  String? _recommendationKey, _recommendationError, _recommendationKind;
  bool _recommendationsLoading = false;
  int _recommendationGeneration = 0;

  @override
  void initState() {
    super.initState();
    queue = PlayQueue(playback, _playTrack)..addListener(_queueChanged);
    grooveAudioHandler?.attach(playback, queue);
    radio = RadioStation(queue, RadioSource.fetch)
      ..addListener(_playbackChanged);
    downloads = DownloadBatch(
      isDownloaded: _isDownloaded,
      download: (track) => _saveDownload(track),
    )..addListener(_playbackChanged);
    searchSession.addListener(_playbackChanged);
    library
        .load()
        .then((_) {
          if (mounted) {
            setState(() => ready = true);
            _loadRecommendations();
          }
        })
        .catchError((Object e) {
          if (mounted) {
            setState(() => problem = 'Не удалось открыть медиатеку: $e');
          }
        });
    playback.addListener(_playbackChanged);
  }

  void _playbackChanged() {
    if (mounted) {
      final url = playback.current?['url'];
      if (playback.error != null && url is String) streams.invalidate(url);
      setState(() {});
      if (playback.duration > Duration.zero &&
          playback.duration - playback.position < const Duration(seconds: 75)) {
        _prefetchNext();
      }
    }
  }

  void _queueChanged() {
    _playbackChanged();
    _prefetchNext();
  }

  void _prefetchNext() {
    if (!mounted ||
        playback.loading ||
        _prefetching ||
        queue.shuffle ||
        !queue.hasCurrent ||
        playback.current?['id'] != queue.tracks[queue.index]['id']) {
      return;
    }
    if (queue.index + 1 >= queue.tracks.length) return;
    final track = queue.tracks[queue.index + 1];
    _prefetchTrack(track);
  }

  void _prefetchTrack(Map<String, dynamic> track) {
    if (!mounted || playback.loading || _prefetching) return;
    final url = track['url'];
    if (url is! String ||
        url.isEmpty ||
        library.downloads.containsKey(track['id'])) {
      return;
    }
    if (url == _prefetchedUrl &&
        (streams.isFresh(url) ||
            (_prefetchAttempt != null &&
                DateTime.now().difference(_prefetchAttempt!) <
                    const Duration(seconds: 45)))) {
      return;
    }
    _prefetchedUrl = url;
    _prefetchAttempt = DateTime.now();
    _prefetching = true;
    unawaited(
      streams
          .resolve(url)
          .then<void>((_) {}, onError: (Object _, StackTrace __) {})
          .whenComplete(() {
            _prefetching = false;
            if (mounted) _prefetchNext();
          }),
    );
  }

  @override
  void dispose() {
    _statusTimer?.cancel();
    _recommendationGeneration++;
    downloads.removeListener(_playbackChanged);
    downloads.dispose();
    grooveAudioHandler?.detach();
    playback.removeListener(_playbackChanged);
    radio.removeListener(_playbackChanged);
    radio.dispose();
    queue.removeListener(_queueChanged);
    queue.dispose();
    searchSession.removeListener(_playbackChanged);
    searchSession.dispose();
    playback.dispose();
    query.dispose();
    focus.dispose();
    super.dispose();
  }

  void message(String value) {
    if (!mounted) return;
    _statusTimer?.cancel();
    setState(() => _statusMessage = value);
    _statusTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _statusMessage = null);
    });
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      problem = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => problem = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<bool> persist() async {
    try {
      await library.save();
      if (mounted) setState(() {});
      return true;
    } catch (e) {
      message('Не удалось сохранить изменения: $e');
      return false;
    }
  }

  Future<String?> ask(
    String title, {
    String hint = '',
    bool secret = false,
    String initial = '',
    int lines = 1,
  }) => showDialog<String>(
    context: context,
    builder: (_) => InputPromptDialog(
      title: title,
      hint: hint,
      secret: secret,
      initial: initial,
      lines: lines,
    ),
  );

  Future<bool> confirm(String title, String text) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(text),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Удалить'),
            ),
          ],
        ),
      ) ??
      false;
  Future<void> search([String? term]) async {
    final value = (term ?? query.text).trim();
    if (value.isEmpty) return;
    query.text = value;
    focus.unfocus();
    setState(() {
      _artistGeneration++;
      page = 0;
    });
    await searchSession.search(value);
    if (mounted &&
        searchSession.query == value &&
        searchSession.results.isNotEmpty &&
        !playback.loading) {
      _prefetchTrack(searchSession.results.first);
    }
  }

  Future<void> loadMore() => searchSession.loadMore();

  Future<void> _loadRecommendations({bool force = false}) async {
    final seeds = library.likes.reversed
        .map(RadioSource.youtubeId)
        .whereType<String>()
        .toSet()
        .take(3)
        .toList();
    final key = seeds.join(',');
    if (!force && _recommendationKey == key) return;
    final generation = ++_recommendationGeneration;
    setState(() {
      _recommendationKey = key;
      _recommendationsLoading = true;
      _recommendationError = null;
      _recommendations = [];
      _recommendationKind = seeds.isEmpty ? 'charts' : 'personal';
    });
    try {
      final response = await RadioSource.request({
        'action': 'home',
        'seeds': seeds,
      });
      final tracks = (response['tracks'] as List? ?? [])
          .whereType<Map>()
          .map((x) => Map<String, dynamic>.from(x))
          .where(
            (x) => RadioSource.youtubeId(x) != null && x['title'] is String,
          )
          .toList();
      if (!mounted || generation != _recommendationGeneration) return;
      setState(() {
        _recommendations = tracks;
        _recommendationKind = response['kind'] == 'personal'
            ? 'personal'
            : 'charts';
        _recommendationsLoading = false;
      });
    } catch (_) {
      if (!mounted || generation != _recommendationGeneration) return;
      setState(() {
        _recommendationsLoading = false;
        _recommendationError = 'Не удалось загрузить рекомендации';
      });
    }
  }

  bool liked(Map t) => library.likes.any((e) => e['id'] == t['id']);
  Future<void> like(Map<String, dynamic> t) async {
    if (liked(t)) {
      library.likes.removeWhere((e) => e['id'] == t['id']);
    } else {
      library.likes.add(Map.of(t));
    }
    await persist();
    if (mounted && page == 0 && lastSearch == null) _loadRecommendations();
  }

  Future<void> _playTrack(Map<String, dynamic> t) async {
    await grooveAudioHandler?.activate();
    await playback.play(
      t,
      () => streams.resolve(t['url'] as String),
      localPath: library.downloads[t['id']],
    );
    _prefetchNext();
  }

  Future<void> play(
    Map<String, dynamic> t, {
    List<Map<String, dynamic>>? contextTracks,
  }) {
    final tracks = contextTracks ?? [t];
    final selected = tracks.indexWhere((item) => identical(item, t));
    return queue.start(
      tracks,
      selected < 0
          ? tracks.indexWhere((item) => item['id'] == t['id'])
          : selected,
    );
  }

  Future<bool> _isDownloaded(Map<String, dynamic> track) async {
    final path = library.downloads[track['id']];
    return path != null && await File(path).exists();
  }

  Future<void> _saveDownload(
    Map<String, dynamic> track, {
    bool addToLikes = false,
  }) async {
    final id = track['id'], url = track['url'];
    if (id is! String || id.isEmpty || url is! String || url.isEmpty) {
      throw StateError('У трека нет адреса для скачивания');
    }
    final path = await Extractor.download(url);
    if (!await File(path).exists()) {
      throw StateError('Не удалось найти скачанный файл');
    }
    final oldPath = library.downloads[id];
    final oldTrack = library.downloadTracks[id];
    final addedLike = addToLikes && !liked(track);
    library.downloads[id] = path;
    library.downloadTracks[id] = Map.of(track);
    if (addedLike) library.likes.add(Map.of(track));
    if (!await persist()) {
      if (oldPath == null) {
        library.downloads.remove(id);
      } else {
        library.downloads[id] = oldPath;
      }
      if (oldTrack == null) {
        library.downloadTracks.remove(id);
      } else {
        library.downloadTracks[id] = oldTrack;
      }
      if (addedLike) library.likes.removeWhere((item) => item['id'] == id);
      throw StateError('Не удалось сохранить запись о загрузке');
    }
  }

  Future<void> download(Map<String, dynamic> track) async {
    if (downloads.running) {
      message('Сначала завершите текущую загрузку списка');
      return;
    }
    await run(() async {
      if (await _isDownloaded(track)) {
        message('Трек уже скачан');
        return;
      }
      await _saveDownload(track, addToLikes: true);
      message('Трек доступен без сети');
    });
  }

  Future<void> downloadAll(List<Map<String, dynamic>> tracks) async {
    if (downloads.running || busy) {
      message('Уже выполняется другая загрузка');
      return;
    }
    if (tracks.isEmpty) {
      message('В списке нет треков');
      return;
    }
    await downloads.start(tracks);
  }

  String _shortDownloadError(Object error) {
    final text = '$error'.replaceAll(RegExp(r'https?://\S+'), '[ссылка]');
    return text.length > 180 ? '${text.substring(0, 180)}…' : text;
  }

  void showDownloadFailures() {
    final failures = List<DownloadFailure>.of(downloads.failures);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Не удалось скачать: ${failures.length}'),
        content: SizedBox(
          width: 420,
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final failure in failures)
                ListTile(
                  title: Text(
                    '${failure.track['title'] ?? 'Трек'}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(_shortDownloadError(failure.error)),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Закрыть'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              downloadAll(failures.map((f) => f.track).toList());
            },
            child: const Text('Повторить'),
          ),
        ],
      ),
    );
  }

  Future<void> removeDownload(Map<String, dynamic> t) async {
    final path = library.downloads[t['id']];
    if (path == null) return;
    if (!await confirm(
      'Удалить загрузку?',
      'Трек останется в медиатеке, но для его прослушивания понадобится интернет.',
    )) {
      return;
    }
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
      library.downloads.remove(t['id']);
      library.downloadTracks.remove(t['id']);
      await persist();
    } catch (e) {
      message('Не удалось удалить файл: $e');
    }
  }

  Future<void> createPlaylist() async {
    final name = await ask('Новый плейлист', hint: 'Название');
    if (name == null || name.trim().isEmpty) return;
    library.playlists.add({'name': name.trim(), 'tracks': <dynamic>[]});
    await persist();
  }

  Future<void> createPlaylistFromQueue(
    List<Map<String, dynamic>> tracks,
  ) async {
    if (tracks.isEmpty) {
      message('Очередь пуста');
      return;
    }
    final name = await ask('Плейлист из очереди', hint: 'Название плейлиста');
    if (name == null || name.trim().isEmpty) return;
    final playlist = <String, dynamic>{
      'name': name.trim(),
      'tracks': tracks.map((t) => Map<String, dynamic>.of(t)).toList(),
    };
    library.playlists.add(playlist);
    if (await persist()) {
      message('Плейлист создан: ${tracks.length} треков');
    } else {
      library.playlists.remove(playlist);
      if (mounted) setState(() {});
    }
  }

  Future<void> addQueueToPlaylist(List<Map<String, dynamic>> tracks) async {
    if (tracks.isEmpty) {
      message('Очередь пуста');
      return;
    }
    final selected = await showDialog<int>(
      context: context,
      builder: (_) => PlaylistChoiceDialog(
        names: library.playlists.map((p) => '${p['name']}').toList(),
      ),
    );
    if (selected == null || !mounted) return;
    if (selected == -1) {
      await createPlaylistFromQueue(tracks);
      return;
    }
    if (selected < 0 || selected >= library.playlists.length) return;
    final playlist = library.playlists[selected];
    final existing = playlist['tracks'] as List;
    final ids = existing.whereType<Map>().map((t) => t['id']).toSet();
    final added = <Map<String, dynamic>>[];
    for (final track in tracks) {
      if (ids.add(track['id'])) added.add(Map<String, dynamic>.of(track));
    }
    if (added.isEmpty) {
      message('Все треки уже есть в плейлисте');
      return;
    }
    existing.addAll(added);
    if (await persist()) {
      message(
        'Добавлено ${added.length}, пропущено ${tracks.length - added.length}',
      );
    } else {
      for (final track in added) {
        existing.remove(track);
      }
      if (mounted) setState(() {});
    }
  }

  Future<void> sharePlaylist(Map<String, dynamic> playlist) async {
    final password = await ask(
      'Пароль для плейлиста',
      hint: 'Не менее 10 символов',
      secret: true,
    );
    if (password == null || !mounted) return;
    await run(() async {
      final text = await PlaylistTransfer.seal(playlist, password);
      await Clipboard.setData(ClipboardData(text: text));
      message('Копия плейлиста в буфере обмена');
    });
  }

  Future<void> importPlaylist() async {
    final encrypted = await ask(
      'Импорт плейлиста',
      hint: 'Вставьте зашифрованный текст',
      lines: 6,
    );
    if (encrypted == null || encrypted.trim().isEmpty || !mounted) return;
    final password = await ask(
      'Пароль от плейлиста',
      hint: 'Не менее 10 символов',
      secret: true,
    );
    if (password == null || !mounted) return;
    await run(() async {
      final Map<String, dynamic> playlist;
      try {
        playlist = await PlaylistTransfer.open(encrypted.trim(), password);
      } catch (_) {
        throw const FormatException(
          'Не удалось открыть плейлист. Проверьте текст и пароль.',
        );
      }
      library.playlists.add(playlist);
      if (await persist()) {
        message('Плейлист «${playlist['name']}» добавлен');
      } else {
        library.playlists.remove(playlist);
        if (mounted) setState(() {});
      }
    });
  }

  Future<void> addToPlaylist(Map<String, dynamic> track) async {
    final i = await showDialog<int>(
      context: context,
      builder: (_) => PlaylistChoiceDialog(
        names: library.playlists.map((p) => '${p['name']}').toList(),
      ),
    );
    if (i == null) return;
    if (i == -1) {
      final name = await ask('Новый плейлист', hint: 'Название');
      if (name == null || name.trim().isEmpty) return;
      final playlist = <String, dynamic>{
        'name': name.trim(),
        'tracks': <dynamic>[Map.of(track)],
      };
      library.playlists.add(playlist);
      if (await persist()) {
        message('Плейлист создан, трек добавлен');
      } else {
        library.playlists.remove(playlist);
        if (mounted) setState(() {});
      }
      return;
    }
    final tracks = library.playlists[i]['tracks'] as List;
    if (tracks.any((e) => e['id'] == track['id'])) {
      message('Этот трек уже в плейлисте');
      return;
    }
    tracks.add(Map.of(track));
    await persist();
    message('Добавлено в плейлист');
  }

  Future<void> openArtist(Map<String, dynamic> source) async {
    final origin = page == 6 || page == 7 || page == 8 ? _profileOrigin : page;
    final generation = ++_artistGeneration;
    final rawName = '${source['name'] ?? source['artist'] ?? ''}'.trim();
    final name = rawName
        .replaceFirst(RegExp(r'\s+-\s+Topic$', caseSensitive: false), '')
        .trim();
    setState(() {
      _profileOrigin = origin;
      page = 6;
      _artistProfile = null;
      _albumProfile = null;
      _artistError = null;
      _artistLoading = true;
    });
    try {
      var id = ArtistSource.channelId(source);
      if (id == null) {
        if (name.isEmpty || name == 'Неизвестный исполнитель') {
          throw StateError('Имя исполнителя недоступно');
        }
        final matches = await ArtistSource.find(name);
        if (!mounted || generation != _artistGeneration) return;
        if (matches.isEmpty) throw StateError('Профиль исполнителя не найден');
        final exact = matches
            .where(
              (item) =>
                  '${item['name']}'.trim().toLowerCase() == name.toLowerCase(),
            )
            .toList();
        Map<String, dynamic>? selected;
        if (exact.length == 1) {
          selected = exact.first;
        } else {
          selected = await showDialog<Map<String, dynamic>>(
            context: context,
            builder: (ctx) => SimpleDialog(
              title: Text('Выберите исполнителя: $name'),
              children: [
                for (final candidate in (exact.isNotEmpty ? exact : matches))
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(ctx, candidate),
                    child: Row(
                      children: [
                        Cover(track: candidate, size: 40),
                        const SizedBox(width: 12),
                        Expanded(child: Text('${candidate['name']}')),
                      ],
                    ),
                  ),
              ],
            ),
          );
        }
        if (!mounted || generation != _artistGeneration) return;
        if (selected == null) {
          setState(() {
            page = origin;
            _artistLoading = false;
          });
          return;
        }
        id = ArtistSource.channelId(selected);
      }
      if (id == null) {
        throw StateError('У исполнителя нет идентификатора профиля');
      }
      final profile = await ArtistSource.artist(id);
      if (!mounted || generation != _artistGeneration) return;
      if (profile['name'] is! String || (profile['name'] as String).isEmpty) {
        throw FormatException('Профиль исполнителя недоступен');
      }
      setState(() {
        _artistProfile = profile;
        _artistLoading = false;
      });
      final legacy = library.subscriptions.indexWhere(
        (item) => identical(item, source),
      );
      if (legacy >= 0 && library.subscriptions[legacy]['artistId'] != id) {
        library.subscriptions[legacy]['artistId'] = id;
        await persist();
      }
    } catch (e) {
      if (mounted && generation == _artistGeneration) {
        setState(() {
          _artistError = '$e';
          _artistLoading = false;
        });
      }
    }
  }

  Future<void> openAlbum(Map<String, dynamic> album) async {
    final id = album['id'];
    if (id is! String) return;
    final generation = ++_artistGeneration;
    final origin = page == 8 ? 8 : 6;
    setState(() {
      _albumReturn = origin;
      page = 7;
      _albumProfile = null;
      _artistError = null;
      _artistLoading = true;
    });
    try {
      final data = await ArtistSource.album(id);
      if (!mounted || generation != _artistGeneration) return;
      setState(() {
        _albumProfile = data;
        _artistLoading = false;
      });
    } catch (e) {
      if (mounted && generation == _artistGeneration) {
        setState(() {
          _artistError = '$e';
          _artistLoading = false;
        });
      }
    }
  }

  Future<void> openArtistCatalog(String kind) async {
    final profile = _artistProfile;
    if (profile == null) return;
    final id = profile['${kind}BrowseId'];
    if (id is! String || id.isEmpty) return;
    final generation = ++_artistGeneration;
    setState(() {
      _catalogKind = kind;
      _artistCatalog = null;
      _artistError = null;
      _artistLoading = true;
      page = 8;
    });
    try {
      final data = kind == 'songs'
          ? await ArtistSource.songs(id)
          : await ArtistSource.releases(
              id,
              '${profile['${kind}Params'] ?? ''}',
              kind,
            );
      if (!mounted || generation != _artistGeneration) return;
      setState(() {
        _artistCatalog = data;
        _artistLoading = false;
      });
    } catch (e) {
      if (mounted && generation == _artistGeneration) {
        setState(() {
          _artistError = '$e';
          _artistLoading = false;
        });
      }
    }
  }

  void openNowPlaying() {
    if (playback.current == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => NowPlayingPage(
          playback: playback,
          queue: queue,
          isLiked: liked,
          onLike: like,
          onAddToPlaylist: addToPlaylist,
          onOpenQueue: showQueue,
        ),
      ),
    );
  }

  void showQueue() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: panel,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetContext) => AnimatedBuilder(
        animation: Listenable.merge([queue, radio, downloads]),
        builder: (context, _) => SizedBox(
          height: MediaQuery.sizeOf(context).height * .72,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 12, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Очередь воспроизведения',
                            style: TextStyle(
                              fontSize: 21,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            '${queue.tracks.length} треков',
                            style: const TextStyle(color: muted),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Очистить далее',
                      onPressed: () {
                        if (radio.active) {
                          radio.stop();
                          message('Радио остановлено');
                        }
                        queue.clearUpcoming();
                      },
                      icon: const Icon(Icons.playlist_remove_rounded),
                    ),
                    IconButton(
                      tooltip: 'Закрыть',
                      onPressed: () => Navigator.pop(sheetContext),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    TextButton.icon(
                      onPressed: queue.tracks.isEmpty
                          ? null
                          : () {
                              final snapshot = queue.tracks
                                  .map((t) => Map<String, dynamic>.of(t))
                                  .toList();
                              Navigator.pop(sheetContext);
                              addQueueToPlaylist(snapshot);
                            },
                      icon: const Icon(Icons.playlist_add_rounded),
                      label: const Text('В плейлист'),
                    ),
                    TextButton.icon(
                      onPressed: queue.tracks.isEmpty || downloads.running
                          ? null
                          : () => downloadAll(queue.tracks),
                      icon: const Icon(Icons.download_rounded),
                      label: const Text('Скачать все'),
                    ),
                  ],
                ),
              ),
              if (downloads.running)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Загрузка ${downloads.completed}/${downloads.total}',
                          style: const TextStyle(color: muted),
                        ),
                      ),
                      TextButton(
                        onPressed: downloads.cancelling
                            ? null
                            : downloads.cancel,
                        child: Text(
                          downloads.cancelling
                              ? 'Останавливаем…'
                              : 'Остановить',
                        ),
                      ),
                    ],
                  ),
                ),
              if (radio.active)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 16, 10),
                  child: Row(
                    children: [
                      const Icon(Icons.radio_rounded, color: accent, size: 19),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          radio.loading
                              ? 'Подбираем продолжение…'
                              : (radio.error ??
                                    radio.warning ??
                                    'Радио · ${radio.label}${radio.strategy == 'temporary_playlist' ? ' · копия YouTube' : ''}'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: muted, fontSize: 12),
                        ),
                      ),
                      if (radio.exhausted)
                        TextButton(
                          onPressed: radio.refill,
                          child: const Text('Повторить'),
                        ),
                      TextButton(
                        onPressed: radio.stop,
                        child: const Text('Остановить радио'),
                      ),
                    ],
                  ),
                ),
              if (queue.tracks.isEmpty)
                const Expanded(
                  child: Center(
                    child: Text(
                      'Очередь пуста',
                      style: TextStyle(color: muted),
                    ),
                  ),
                )
              else
                Expanded(
                  child: ReorderableListView.builder(
                    buildDefaultDragHandles: false,
                    itemCount: queue.tracks.length,
                    onReorder: queue.reorder,
                    itemBuilder: (context, i) {
                      final t = queue.tracks[i];
                      final current = i == queue.index;
                      return ListTile(
                        key: ObjectKey(t),
                        onTap: () => queue.playAt(i),
                        leading: Cover(track: t, size: 46),
                        title: Text(
                          '${t['title'] ?? ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: current ? accent : ink,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        subtitle: Text(
                          current
                              ? 'Сейчас играет · ${t['artist'] ?? ''}'
                              : '${t['artist'] ?? ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: muted),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'Убрать из очереди',
                              onPressed: () => queue.removeAt(i),
                              icon: const Icon(Icons.close, color: muted),
                            ),
                            ReorderableDragStartListener(
                              index: i,
                              child: const Padding(
                                padding: EdgeInsets.all(10),
                                child: Icon(
                                  Icons.drag_handle_rounded,
                                  color: muted,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> startRadio(
    List<Map<String, dynamic>> tracks,
    String label, {
    bool fromPlaylist = false,
  }) async {
    if (radio.loading) {
      message('Подождите, пока загрузятся рекомендации');
      return;
    }
    await radio.start(tracks, title: label, fromPlaylist: fromPlaylist);
    if (!mounted) return;
    if (radio.error != null) {
      message('Не удалось запустить радио: ${radio.error}');
    } else if (radio.active && radio.warning != null) {
      message(radio.warning!);
    }
  }

  Future<void> subscribe(Map<String, dynamic> track) async {
    final name = '${track['artist'] ?? ''}';
    if (name.isEmpty || name == 'Неизвестный исполнитель') {
      message('Имя исполнителя недоступно');
      return;
    }
    final id = ArtistSource.channelId(track);
    if (!library.subscriptions.any((e) => _sameArtist(e, id, name))) {
      library.subscriptions.add({
        'name': name,
        'url': track['channelUrl'] ?? '',
        if (id != null) 'artistId': id,
      });
    }
    await persist();
    message('Исполнитель в подписках');
  }

  bool _sameArtist(Map<String, dynamic> existing, String? id, String name) {
    final otherId = ArtistSource.channelId(existing);
    if (id != null && otherId != null) return id == otherId;
    return '${existing['name'] ?? ''}'.trim().toLowerCase() ==
        name.trim().toLowerCase();
  }

  bool _profileMatches(
    Map<String, dynamic> subscription,
    Map<String, dynamic> profile,
  ) {
    final channel = profile['channelId'];
    return _sameArtist(
          subscription,
          ArtistSource.channelId(profile),
          '${profile['name']}',
        ) ||
        (channel is String &&
            channel.isNotEmpty &&
            ArtistSource.channelId(subscription) == channel);
  }

  Future<void> toggleProfileSubscription() async {
    final profile = _artistProfile;
    if (profile == null) return;
    final id = ArtistSource.channelId(profile), name = '${profile['name']}';
    final position = library.subscriptions.indexWhere(
      (s) => _profileMatches(s, profile),
    );
    if (position >= 0) {
      library.subscriptions.removeAt(position);
    } else {
      library.subscriptions.add({
        'name': name,
        'artistId': id,
        'url': id == null ? '' : 'https://music.youtube.com/channel/$id',
        'thumbnail': profile['thumbnail'] ?? '',
      });
    }
    await persist();
  }

  Future<void> sync(bool export) async {
    if (!export) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Импорт медиатеки'),
          content: const Text(
            'Импорт заменит лайки, подписки и плейлисты. Локальные загрузки сохранятся.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Продолжить'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    String? encrypted;
    if (!export) {
      encrypted = await ask(
        'Зашифрованная копия',
        hint: 'Вставьте текст',
        lines: 6,
      );
      if (encrypted == null || encrypted.isEmpty) return;
    }
    final password = await ask(
      export ? 'Пароль для копии' : 'Пароль от копии',
      hint: 'Не менее 10 символов',
      secret: true,
    );
    if (password == null) return;
    await run(() async {
      if (export) {
        await Clipboard.setData(
          ClipboardData(text: await Vault.seal(library.snapshot(), password)),
        );
        message('Зашифрованная копия в буфере обмена');
      } else {
        library.restore(await Vault.open(encrypted!, password));
        await persist();
        message('Медиатека восстановлена');
      }
    });
  }

  void go(int value) => setState(() {
    _artistGeneration++;
    _artistLoading = false;
    _artistError = null;
    page = value;
  });
  void goHome() {
    focus.unfocus();
    query.clear();
    searchSession.clear();
    go(0);
    if (ready) _loadRecommendations();
  }

  static const names = [
    'Главная',
    'Любимое',
    'Плейлисты',
    'Загрузки',
    'Подписки',
    'Перенос',
  ];
  static const symbols = [
    Icons.home_rounded,
    Icons.favorite_border_rounded,
    Icons.grid_view_rounded,
    Icons.download_done_rounded,
    Icons.people_outline_rounded,
    Icons.lock_outline_rounded,
  ];

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 760;
    return Scaffold(
      backgroundColor: bg,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Row(
                children: [
                  if (wide) sidebar(),
                  Expanded(
                    child: Column(
                      children: [
                        topbar(wide),
                        if (busy || radio.loading)
                          const LinearProgressIndicator(
                            minHeight: 2,
                            color: accent,
                            backgroundColor: panel,
                          ),
                        if (problem != null || playback.error != null)
                          errorBanner(),
                        if (_statusMessage != null) statusBanner(),
                        if (downloads.visible) downloadBanner(),
                        Expanded(
                          child: !ready
                              ? Center(
                                  child: Text(
                                    problem ?? 'Открываем медиатеку…',
                                    style: const TextStyle(color: muted),
                                  ),
                                )
                              : content(wide),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (playback.current != null)
              PlayerBar(
                playback: playback,
                liked: liked(playback.current!),
                onLike: () => like(playback.current!),
                compact: !wide,
                queue: queue,
                onOpenQueue: showQueue,
                onOpen: openNowPlaying,
              ),
            if (!wide) mobileNavigation(),
          ],
        ),
      ),
    );
  }

  Widget errorBanner() => Container(
    width: double.infinity,
    color: const Color(0xff472f39),
    padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 8),
    child: Row(
      children: [
        const Icon(Icons.error_outline, size: 19),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            problem ?? playback.error ?? '',
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        IconButton(
          onPressed: () => setState(() {
            problem = null;
            playback.error = null;
          }),
          icon: const Icon(Icons.close, size: 18),
        ),
      ],
    ),
  );

  Widget statusBanner() => Container(
    width: double.infinity,
    color: const Color(0xff503125),
    padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 8),
    child: Row(
      children: [
        const Icon(Icons.info_outline, size: 19, color: accent),
        const SizedBox(width: 10),
        Expanded(
          child: Text(_statusMessage!, style: const TextStyle(color: ink)),
        ),
        IconButton(
          tooltip: 'Закрыть уведомление',
          onPressed: () {
            _statusTimer?.cancel();
            setState(() => _statusMessage = null);
          },
          icon: const Icon(Icons.close, size: 18, color: ink),
        ),
      ],
    ),
  );

  Widget downloadBanner() => Container(
    width: double.infinity,
    color: const Color(0xff3d2531),
    padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.download_rounded, color: accent, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                downloads.running
                    ? 'Загрузка ${downloads.completed}/${downloads.total}${downloads.cancelling ? ' · останавливаем…' : ''}'
                    : '${downloads.cancelling && downloads.completed < downloads.total ? 'Остановлено' : 'Завершено'} · скачано ${downloads.downloaded}, пропущено ${downloads.skipped}, ошибок ${downloads.failures.length}',
                style: const TextStyle(
                  fontSize: 12,
                  color: ink,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (downloads.failures.isNotEmpty && !downloads.running)
              IconButton(
                tooltip: 'Ошибки загрузки',
                onPressed: showDownloadFailures,
                icon: const Icon(Icons.info_outline, color: accent),
              ),
            IconButton(
              tooltip: downloads.running
                  ? 'Остановить загрузку'
                  : 'Закрыть результат загрузки',
              onPressed: downloads.running
                  ? (downloads.cancelling ? null : downloads.cancel)
                  : downloads.dismiss,
              icon: Icon(
                downloads.running ? Icons.stop_circle_outlined : Icons.close,
                color: muted,
              ),
            ),
          ],
        ),
        if (downloads.running && downloads.total > 0)
          LinearProgressIndicator(
            value: downloads.completed / downloads.total,
            color: accent,
            backgroundColor: panelLight,
            minHeight: 3,
          ),
      ],
    ),
  );
  Widget sidebar() => Container(
    width: 228,
    decoration: const BoxDecoration(
      color: Color(0xff1f111b),
      border: Border(right: BorderSide(color: Color(0xff432736))),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(24, 27, 20, 29),
          child: Row(
            children: [
              BrandMark(size: 34),
              SizedBox(width: 10),
              Text(
                'GROOVE',
                style: TextStyle(
                  fontSize: 16,
                  letterSpacing: 2.2,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(24, 0, 0, 10),
          child: Text(
            'МУЗЫКА',
            style: TextStyle(
              color: muted,
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.6,
            ),
          ),
        ),
        for (var i = 0; i < 5; i++) navItem(i),
        const SizedBox(height: 24),
        const Padding(
          padding: EdgeInsets.fromLTRB(24, 0, 0, 10),
          child: Text(
            'УСТРОЙСТВО',
            style: TextStyle(
              color: muted,
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.6,
            ),
          ),
        ),
        navItem(5),
        const Spacer(),
        Padding(
          padding: const EdgeInsets.all(20),
          child: Text(
            'ВАША МУЗЫКА.\nВАШЕ ПРОСТРАНСТВО.',
            style: TextStyle(
              color: Colors.white.withValues(alpha: .27),
              fontSize: 10,
              height: 1.6,
              letterSpacing: 1.2,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    ),
  );
  Widget navItem(int i) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
    child: Material(
      color: page == i ? const Color(0xff492839) : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => i == 0 ? goHome() : go(i),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          child: Row(
            children: [
              Icon(symbols[i], size: 20, color: page == i ? accent : muted),
              const SizedBox(width: 12),
              Text(
                names[i],
                style: TextStyle(
                  color: page == i ? ink : muted,
                  fontWeight: page == i ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  Widget topbar(bool wide) => Container(
    height: 76,
    padding: EdgeInsets.symmetric(horizontal: wide ? 34 : 18),
    child: Row(
      children: [
        if (!wide) ...[const BrandMark(size: 31), const SizedBox(width: 12)],
        Expanded(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: TextField(
              controller: query,
              focusNode: focus,
              onSubmitted: search,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Трек, исполнитель или ссылка',
                isDense: true,
                prefixIcon: const Icon(Icons.search, color: muted),
                suffixIcon: IconButton(
                  tooltip: 'Найти',
                  icon: const Icon(Icons.arrow_forward_rounded, color: accent),
                  onPressed: () => search(),
                ),
              ),
            ),
          ),
        ),
        if (wide) ...[
          const SizedBox(width: 20),
          const Text(
            'ЛИЧНАЯ МЕДИАТЕКА',
            style: TextStyle(
              color: muted,
              letterSpacing: 1.2,
              fontSize: 10,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ],
    ),
  );
  Widget mobileNavigation() {
    const pages = [0, 1, 2, 9];
    const labels = ['Главная', 'Любимое', 'Плейлисты', 'Профиль'];
    const icons = [
      Icons.home_rounded,
      Icons.favorite_border_rounded,
      Icons.grid_view_rounded,
      Icons.person_outline_rounded,
    ];
    final source = page >= 6 && page <= 8 ? _profileOrigin : page;
    final selected = [3, 4, 5, 9].contains(source) ? 9 : source;
    return Container(
      height: 66,
      decoration: const BoxDecoration(
        color: Color(0xff241620),
        border: Border(top: BorderSide(color: Color(0xff432b38))),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          for (var i = 0; i < pages.length; i++)
            Expanded(
              child: InkWell(
                onTap: () => pages[i] == 0 ? goHome() : go(pages[i]),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      icons[i],
                      size: 21,
                      color: selected == pages[i] ? accent : muted,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      labels[i],
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 9,
                        color: selected == pages[i] ? accent : muted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget content(bool wide) => switch (page) {
    0 => searchPage(wide),
    1 => collectionPage(
      'Любимые треки',
      'Всё, что хочется сохранить рядом',
      library.likes,
      wide,
      icon: Icons.favorite,
    ),
    2 => playlistsPage(wide),
    3 => collectionPage(
      'Загрузки',
      'Треки, доступные без интернета',
      library.downloadTracks.values.toList(),
      wide,
      icon: Icons.download_done_rounded,
    ),
    4 => subscriptionsPage(wide),
    6 => artistPage(wide),
    7 => albumPage(wide),
    8 => artistCatalogPage(wide),
    9 => profilePage(wide),
    _ => syncPage(wide),
  };
  Widget scroll(Widget child, bool wide) => SingleChildScrollView(
    padding: EdgeInsets.fromLTRB(wide ? 36 : 20, 20, wide ? 36 : 20, 42),
    child: Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1160),
        child: child,
      ),
    ),
  );
  Widget heading(
    String overline,
    String title,
    String subtitle, {
    Widget? action,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 25),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                overline,
                style: const TextStyle(
                  color: accent,
                  fontSize: 10,
                  letterSpacing: 1.8,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 30,
                  height: 1.1,
                  letterSpacing: -.8,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              Text(subtitle, style: const TextStyle(color: muted, height: 1.4)),
            ],
          ),
        ),
        if (action != null) action,
      ],
    ),
  );
  Widget searchPage(bool wide) => lastSearch != null
      ? searchResults(wide)
      : scroll(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (lastSearch == null) ...[
                hero(wide),
                const SizedBox(height: 34),
                recommendationSection(wide),
                const SizedBox(height: 34),
                heading(
                  'НАЧНИТЕ С ПОИСКА',
                  'Что слушаем?',
                  'Введите название, исполнителя или ссылку выше.',
                ),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final s in ['Электроника', 'Джаз', 'Инди', 'Классика'])
                      ActionChip(
                        label: Text(s),
                        backgroundColor: panelLight,
                        side: BorderSide.none,
                        onPressed: () => search(s),
                      ),
                  ],
                ),
                if (library.likes.isNotEmpty) ...[
                  const SizedBox(height: 36),
                  sectionTitle(
                    'Недавно добавленные',
                    '${library.likes.length} в любимом',
                    () => go(1),
                  ),
                  const SizedBox(height: 14),
                  for (final t in library.likes.reversed.take(5))
                    trackRow(
                      t,
                      wide: wide,
                      contextTracks: library.likes.reversed.toList(),
                    ),
                ],
              ] else ...[
                heading(
                  'ПОИСК',
                  'Результаты',
                  'По запросу «$lastSearch» · ${results.length} треков',
                ),
                if (results.isEmpty && !busy)
                  empty(
                    'Ничего не найдено',
                    'Попробуйте другой запрос или ссылку.',
                    Icons.search_rounded,
                  ),
                for (final t in results) trackRow(t, wide: wide),
              ],
            ],
          ),
          wide,
        );
  Widget searchResults(bool wide) => NotificationListener<ScrollNotification>(
    onNotification: (notification) {
      if (notification.metrics.extentAfter < 650 &&
          !searchLoading &&
          hasMore &&
          searchError == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && page == 0) loadMore();
        });
      }
      return false;
    },
    child: ListView.builder(
      padding: EdgeInsets.fromLTRB(wide ? 36 : 20, 20, wide ? 36 : 20, 42),
      itemCount: results.length + 2,
      itemBuilder: (context, i) {
        Widget child;
        if (i == 0) {
          child = heading(
            'ПОИСК',
            'Результаты',
            'По запросу «$lastSearch» · загружено ${results.length}',
          );
        } else if (i <= results.length) {
          child = trackRow(results[i - 1], wide: wide, contextTracks: results);
        } else if (searchLoading) {
          child = const Padding(
            padding: EdgeInsets.all(22),
            child: Center(child: CircularProgressIndicator()),
          );
        } else if (searchError != null) {
          child = Column(
            children: [
              Text(
                'Не удалось загрузить результаты: $searchError',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: muted),
              ),
              TextButton(onPressed: loadMore, child: const Text('Повторить')),
            ],
          );
        } else if (results.isEmpty) {
          child = empty(
            'Ничего не найдено',
            'Попробуйте другой запрос или ссылку.',
            Icons.search_rounded,
          );
        } else {
          child = Padding(
            padding: const EdgeInsets.all(18),
            child: Center(
              child: Text(
                hasMore
                    ? 'Прокрутите вниз, чтобы загрузить ещё'
                    : 'Результаты закончились',
                style: const TextStyle(color: muted),
              ),
            ),
          );
        }
        return Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1160),
            child: child,
          ),
        );
      },
    ),
  );

  Widget recommendationSection(bool wide) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'РЕКОМЕНДАЦИИ',
                  style: TextStyle(
                    color: accent,
                    fontSize: 10,
                    letterSpacing: 1.8,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  _recommendationKind == 'personal'
                      ? 'На основе любимого'
                      : 'Популярное сейчас',
                  style: const TextStyle(
                    fontSize: 23,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                Text(
                  _recommendationKind == 'personal'
                      ? 'Похожие треки из YouTube Music'
                      : 'Подборка YouTube Music',
                  style: const TextStyle(color: muted, fontSize: 12),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Обновить рекомендации',
            onPressed: _recommendationsLoading
                ? null
                : () => _loadRecommendations(force: true),
            icon: const Icon(Icons.refresh_rounded, color: accent),
          ),
        ],
      ),
      const SizedBox(height: 16),
      if (_recommendationsLoading)
        const Padding(
          padding: EdgeInsets.all(22),
          child: Center(child: CircularProgressIndicator(color: accent)),
        )
      else if (_recommendationError != null || _recommendations.isEmpty)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: panel,
            borderRadius: BorderRadius.circular(15),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _recommendationError ?? 'Пока нет рекомендаций',
                  style: const TextStyle(color: muted),
                ),
              ),
              TextButton(
                onPressed: () => _loadRecommendations(force: true),
                child: const Text('Повторить'),
              ),
            ],
          ),
        )
      else
        SizedBox(
          height: 221,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _recommendations.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final track = _recommendations[index];
              return SizedBox(
                width: 145,
                child: Material(
                  color: panel,
                  borderRadius: BorderRadius.circular(15),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(15),
                    onTap: () => play(track, contextTracks: _recommendations),
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Cover(track: track, size: 129),
                          const SizedBox(height: 8),
                          Text(
                            '${track['title']}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              height: 1.15,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${track['artist'] ?? ''}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11, color: muted),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
    ],
  );
  Widget hero(bool wide) => Container(
    width: double.infinity,
    constraints: const BoxConstraints(minHeight: 220),
    padding: EdgeInsets.all(wide ? 32 : 24),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(20),
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xff9a2644), Color(0xff612354), Color(0xff302244)],
      ),
    ),
    child: Stack(
      children: [
        Positioned(
          right: -20,
          top: -68,
          child: IgnorePointer(
            child: Icon(
              Icons.graphic_eq_rounded,
              size: wide ? 240 : 160,
              color: Colors.white.withValues(alpha: .045),
            ),
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'GROOVE  /  МУЗЫКА В ТВОЁМ РИТМЕ',
              style: TextStyle(
                color: accent,
                fontSize: 10,
                letterSpacing: 1.5,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              'Поймай\nсвою волну.',
              style: TextStyle(
                fontSize: wide ? 38 : 31,
                height: 1.05,
                letterSpacing: -1,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              'Находите музыку и сохраняйте любимое.',
              style: TextStyle(color: Color(0xffd3d5d7)),
            ),
            const SizedBox(height: 21),
            FilledButton.icon(
              onPressed: () => focus.requestFocus(),
              icon: const Icon(Icons.search, size: 18),
              label: const Text('Найти музыку'),
              style: FilledButton.styleFrom(
                backgroundColor: accent,
                foregroundColor: bg,
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 15,
                ),
              ),
            ),
          ],
        ),
      ],
    ),
  );
  Widget sectionTitle(String title, String trailing, VoidCallback onTap) => Row(
    children: [
      Expanded(
        child: Text(
          title,
          style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
        ),
      ),
      TextButton(
        onPressed: onTap,
        child: Text(
          trailing,
          style: const TextStyle(color: muted, fontSize: 12),
        ),
      ),
    ],
  );
  Widget collectionPage(
    String title,
    String subtitle,
    List<Map<String, dynamic>> tracks,
    bool wide, {
    required IconData icon,
  }) => scroll(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        heading('МОЯ МЕДИАТЕКА', title, '$subtitle · ${tracks.length}'),
        if (tracks.isEmpty)
          empty('Здесь пока пусто', 'Добавьте музыку через поиск.', icon),
        for (final t in tracks) trackRow(t, wide: wide, contextTracks: tracks),
      ],
    ),
    wide,
  );
  Widget empty(String title, String body, IconData icon) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(vertical: 58, horizontal: 20),
    decoration: BoxDecoration(
      color: panel,
      borderRadius: BorderRadius.circular(18),
    ),
    child: Column(
      children: [
        Icon(icon, color: accent.withValues(alpha: .65), size: 32),
        const SizedBox(height: 14),
        Text(
          title,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Text(
          body,
          textAlign: TextAlign.center,
          style: const TextStyle(color: muted),
        ),
      ],
    ),
  );
  Widget trackRow(
    Map<String, dynamic> t, {
    required bool wide,
    VoidCallback? remove,
    List<Map<String, dynamic>>? contextTracks,
  }) {
    final isCurrent = playback.current?['id'] == t['id'];
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Material(
        color: isCurrent ? const Color(0xff503042) : panel,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: () => play(t, contextTracks: contextTracks),
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                Cover(track: t, size: 48),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${t['title'] ?? ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: isCurrent ? accent : ink,
                        ),
                      ),
                      const SizedBox(height: 4),
                      GestureDetector(
                        onTap: () => openArtist({
                          'name': t['artist'] ?? '',
                          'artistId': t['artistId'],
                          'channelUrl': t['channelUrl'] ?? '',
                        }),
                        child: Text(
                          '${t['artist'] ?? ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: muted, fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
                if (library.downloads.containsKey(t['id']))
                  const Padding(
                    padding: EdgeInsets.only(left: 4),
                    child: Icon(
                      Icons.offline_pin_rounded,
                      color: accent,
                      size: 16,
                    ),
                  ),
                if (wide && t['duration'] is num)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Text(
                      formatTime(
                        Duration(
                          milliseconds: ((t['duration'] as num) * 1000).round(),
                        ),
                      ),
                      style: const TextStyle(color: muted, fontSize: 12),
                    ),
                  ),
                IconButton(
                  tooltip: liked(t) ? 'Убрать из любимого' : 'В любимое',
                  onPressed: () => like(t),
                  icon: Icon(
                    liked(t)
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    size: 19,
                    color: liked(t) ? accent : muted,
                  ),
                ),
                trackMenu(t, remove),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget trackMenu(Map<String, dynamic> t, VoidCallback? remove) =>
      PopupMenuButton<String>(
        tooltip: 'Действия с треком',
        icon: const Icon(Icons.more_horiz, color: muted),
        color: panelLight,
        onSelected: (v) {
          if (v == 'download') download(t);
          if (v == 'deleteDownload') removeDownload(t);
          if (v == 'playlist') addToPlaylist(t);
          if (v == 'queue') {
            queue.add(t);
            message('Добавлено в очередь');
          }
          if (v == 'next') {
            queue.add(t, next: true);
            message('Сыграет следующим');
          }
          if (v == 'subscribe') subscribe(t);
          if (v == 'radio') startRadio([t], '${t['title'] ?? 'трек'}');
          if (v == 'remove') remove?.call();
        },
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'radio', child: Text('Радио по треку')),
          const PopupMenuItem(
            value: 'next',
            child: Text('Воспроизвести следующим'),
          ),
          const PopupMenuItem(
            value: 'queue',
            child: Text('Добавить в очередь'),
          ),
          PopupMenuItem(
            value: library.downloads.containsKey(t['id'])
                ? 'deleteDownload'
                : 'download',
            child: Text(
              library.downloads.containsKey(t['id'])
                  ? 'Удалить загрузку'
                  : 'Скачать для офлайна',
            ),
          ),
          const PopupMenuItem(
            value: 'playlist',
            child: Text('Добавить в плейлист'),
          ),
          const PopupMenuItem(
            value: 'subscribe',
            child: Text('Подписаться на исполнителя'),
          ),
          if (remove != null)
            const PopupMenuItem(
              value: 'remove',
              child: Text('Убрать из плейлиста'),
            ),
        ],
      );
  Widget playlistsPage(bool wide) => scroll(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        heading(
          'МОЯ МЕДИАТЕКА',
          'Плейлисты',
          'Музыка, собранная вами',
          action: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: 'Импортировать плейлист',
                onPressed: busy ? null : importPlaylist,
                icon: const Icon(Icons.file_download_outlined, color: accent),
              ),
              IconButton.filled(
                tooltip: 'Создать плейлист',
                onPressed: createPlaylist,
                style: IconButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: bg,
                ),
                icon: const Icon(Icons.add),
              ),
            ],
          ),
        ),
        if (library.playlists.isEmpty)
          empty(
            'Создайте первый плейлист',
            'Добавляйте треки из меню поиска или любимого.',
            Icons.grid_view_rounded,
          ),
        for (final p in library.playlists)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Material(
              color: panel,
              borderRadius: BorderRadius.circular(15),
              child: ExpansionTile(
                shape: const Border(),
                collapsedShape: const Border(),
                leading: const PlaylistCover(),
                title: Text(
                  '${p['name']}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  '${(p['tracks'] as List).length} треков',
                  style: const TextStyle(color: muted, fontSize: 12),
                ),
                trailing: PopupMenuButton<String>(
                  icon: const Icon(Icons.more_horiz, color: muted),
                  tooltip: 'Действия с плейлистом',
                  color: panelLight,
                  onSelected: (value) async {
                    if (value == 'share') await sharePlaylist(p);
                    if (value == 'download_all') {
                      await downloadAll(
                        (p['tracks'] as List)
                            .whereType<Map>()
                            .map((e) => Map<String, dynamic>.from(e))
                            .toList(),
                      );
                    }
                    if (value == 'radio') {
                      await startRadio(
                        (p['tracks'] as List)
                            .whereType<Map>()
                            .map((e) => Map<String, dynamic>.from(e))
                            .toList(),
                        '${p['name']}',
                        fromPlaylist: true,
                      );
                    }
                    if (value == 'rename') {
                      final name = await ask(
                        'Переименовать плейлист',
                        initial: p['name'],
                      );
                      if (name != null && name.trim().isNotEmpty) {
                        p['name'] = name.trim();
                        await persist();
                      }
                    }
                    if (value == 'delete' &&
                        await confirm(
                          'Удалить плейлист?',
                          'Список «${p['name']}» будет удалён. Сами треки останутся в медиатеке.',
                        )) {
                      library.playlists.remove(p);
                      await persist();
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: 'share',
                      child: Text('Поделиться плейлистом'),
                    ),
                    PopupMenuItem(
                      value: 'download_all',
                      child: Text('Скачать все треки'),
                    ),
                    PopupMenuItem(
                      value: 'radio',
                      child: Text('Радио по плейлисту'),
                    ),
                    PopupMenuItem(
                      value: 'rename',
                      child: Text('Переименовать'),
                    ),
                    PopupMenuItem(
                      value: 'delete',
                      child: Text('Удалить плейлист'),
                    ),
                  ],
                ),
                childrenPadding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                children: [
                  if ((p['tracks'] as List).isNotEmpty)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: downloads.running
                            ? null
                            : () => downloadAll(
                                (p['tracks'] as List)
                                    .whereType<Map>()
                                    .map((e) => Map<String, dynamic>.from(e))
                                    .toList(),
                              ),
                        icon: const Icon(Icons.download_rounded),
                        label: const Text('Скачать все'),
                      ),
                    ),
                  if ((p['tracks'] as List).isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(18),
                      child: Text(
                        'Добавьте сюда треки из поиска',
                        style: TextStyle(color: muted),
                      ),
                    ),
                  for (final item in p['tracks'] as List)
                    trackRow(
                      Map<String, dynamic>.from(item),
                      wide: wide,
                      contextTracks: (p['tracks'] as List)
                          .map((e) => Map<String, dynamic>.from(e))
                          .toList(),
                      remove: () async {
                        (p['tracks'] as List).remove(item);
                        await persist();
                      },
                    ),
                ],
              ),
            ),
          ),
      ],
    ),
    wide,
  );

  Widget artistPage(bool wide) {
    final profile = _artistProfile;
    return scroll(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextButton.icon(
            onPressed: () => go(_profileOrigin),
            icon: const Icon(Icons.arrow_back),
            label: const Text('Назад'),
          ),
          const SizedBox(height: 12),
          if (_artistLoading)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(50),
                child: CircularProgressIndicator(),
              ),
            )
          else if (_artistError != null)
            empty(
              'Не удалось открыть профиль',
              _artistError!,
              Icons.person_off_outlined,
            )
          else if (profile != null) ...[
            Container(
              width: double.infinity,
              padding: EdgeInsets.all(wide ? 28 : 20),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                gradient: const LinearGradient(
                  colors: [Color(0xff78364d), Color(0xff38203d)],
                ),
              ),
              child: Wrap(
                spacing: 24,
                runSpacing: 16,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ClipOval(
                    child: Cover(track: profile, size: wide ? 140 : 110),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'ИСПОЛНИТЕЛЬ',
                        style: TextStyle(
                          color: accent,
                          fontSize: 10,
                          letterSpacing: 1.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '${profile['name']}',
                        style: const TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if ('${profile['subscribers'] ?? ''}'.isNotEmpty)
                        Text(
                          'Подписчики: ${profile['subscribers']}',
                          style: const TextStyle(color: muted),
                        ),
                      const SizedBox(height: 12),
                      FilledButton.tonalIcon(
                        onPressed: toggleProfileSubscription,
                        icon: Icon(
                          library.subscriptions.any(
                                (s) => _profileMatches(s, profile),
                              )
                              ? Icons.check
                              : Icons.add,
                        ),
                        label: Text(
                          library.subscriptions.any(
                                (s) => _profileMatches(s, profile),
                              )
                              ? 'Вы подписаны'
                              : 'Подписаться',
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if ('${profile['description'] ?? ''}'.isNotEmpty) ...[
              const SizedBox(height: 18),
              Container(
                decoration: BoxDecoration(
                  color: panel,
                  borderRadius: BorderRadius.circular(15),
                ),
                child: ExpansionTile(
                  title: const Text('Об исполнителе'),
                  childrenPadding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
                  children: [
                    Text(
                      '${profile['description']}',
                      style: const TextStyle(color: muted, height: 1.5),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 30),
            const Text(
              'Популярные треки',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
            ),
            if (profile['songsBrowseId'] is String)
              TextButton(
                onPressed: () => openArtistCatalog('songs'),
                child: const Text('Все треки'),
              ),
            const SizedBox(height: 12),
            if ((profile['songs'] as List? ?? []).isEmpty)
              const Text(
                'Нет доступных треков',
                style: TextStyle(color: muted),
              ),
            for (final t in (profile['songs'] as List? ?? []).whereType<Map>())
              trackRow(
                Map<String, dynamic>.from(t),
                wide: wide,
                contextTracks: (profile['songs'] as List)
                    .whereType<Map>()
                    .map((x) => Map<String, dynamic>.from(x))
                    .toList(),
              ),
            if ((profile['albums'] as List? ?? []).isNotEmpty) ...[
              const SizedBox(height: 30),
              const Text(
                'Альбомы и синглы',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
              ),
              Wrap(
                children: [
                  if (profile['albumsBrowseId'] is String)
                    TextButton(
                      onPressed: () => openArtistCatalog('albums'),
                      child: const Text('Все альбомы'),
                    ),
                  if (profile['singlesBrowseId'] is String)
                    TextButton(
                      onPressed: () => openArtistCatalog('singles'),
                      child: const Text('Все синглы'),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              SizedBox(
                height: 210,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: (profile['albums'] as List).length,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  itemBuilder: (_, i) {
                    final album = Map<String, dynamic>.from(
                      (profile['albums'] as List)[i],
                    );
                    return SizedBox(
                      width: 150,
                      child: Material(
                        color: panel,
                        borderRadius: BorderRadius.circular(13),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(13),
                          onTap: () => openAlbum(album),
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Cover(track: album, size: 130),
                                const SizedBox(height: 8),
                                Text(
                                  '${album['title']}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  '${album['type']} · ${album['year']}',
                                  maxLines: 1,
                                  style: const TextStyle(
                                    color: muted,
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ],
        ],
      ),
      wide,
    );
  }

  Widget artistCatalogPage(bool wide) {
    final title = switch (_catalogKind) {
      'songs' => 'Все треки',
      'albums' => 'Все альбомы',
      _ => 'Все синглы',
    };
    final entries =
        (_artistCatalog?[_catalogKind == 'songs' ? 'tracks' : 'albums']
                    as List? ??
                [])
            .whereType<Map>()
            .map((x) => Map<String, dynamic>.from(x))
            .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextButton.icon(
          onPressed: () => go(6),
          icon: const Icon(Icons.arrow_back),
          label: const Text('К исполнителю'),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            title,
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
          ),
        ),
        Expanded(
          child: _artistLoading
              ? const Center(child: CircularProgressIndicator())
              : _artistError != null
              ? empty(
                  'Не удалось загрузить каталог',
                  _artistError!,
                  Icons.error_outline,
                )
              : entries.isEmpty
              ? const Center(
                  child: Text(
                    'Нет доступных записей',
                    style: TextStyle(color: muted),
                  ),
                )
              : ListView.builder(
                  itemCount: entries.length,
                  itemBuilder: (context, index) {
                    final entry = entries[index];
                    if (_catalogKind == 'songs') {
                      return trackRow(
                        entry,
                        wide: wide,
                        contextTracks: entries,
                      );
                    }
                    return ListTile(
                      leading: Cover(track: entry, size: 50),
                      title: Text(
                        '${entry['title']}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '${entry['type'] ?? ''} · ${entry['year'] ?? ''}',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => openAlbum(entry),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget albumPage(bool wide) {
    final album = _albumProfile;
    final tracks = (album?['tracks'] as List? ?? [])
        .whereType<Map>()
        .map((x) => Map<String, dynamic>.from(x))
        .toList();
    return scroll(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextButton.icon(
            onPressed: () => go(_albumReturn),
            icon: const Icon(Icons.arrow_back),
            label: Text(_albumReturn == 8 ? 'К каталогу' : 'К исполнителю'),
          ),
          const SizedBox(height: 18),
          if (_artistLoading)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(50),
                child: CircularProgressIndicator(),
              ),
            )
          else if (_artistError != null)
            empty(
              'Не удалось открыть релиз',
              _artistError!,
              Icons.album_outlined,
            )
          else if (album != null) ...[
            Wrap(
              spacing: 20,
              runSpacing: 16,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Cover(track: album, size: 150),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'РЕЛИЗ',
                      style: TextStyle(
                        color: accent,
                        letterSpacing: 1.4,
                        fontWeight: FontWeight.bold,
                        fontSize: 10,
                      ),
                    ),
                    Text(
                      '${album['title']}',
                      style: const TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      '${album['year']} · ${tracks.length} треков',
                      style: const TextStyle(color: muted),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 26),
            if (tracks.isEmpty)
              const Text(
                'Нет доступных треков',
                style: TextStyle(color: muted),
              ),
            for (final t in tracks)
              trackRow(t, wide: wide, contextTracks: tracks),
          ],
        ],
      ),
      wide,
    );
  }

  Widget subscriptionsPage(bool wide) => scroll(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        heading(
          'МОЯ МЕДИАТЕКА',
          'Подписки',
          'Исполнители, которых вы сохранили',
        ),
        if (library.subscriptions.isEmpty)
          empty(
            'Пока нет подписок',
            'Добавьте исполнителя из меню трека.',
            Icons.people_outline_rounded,
          ),
        for (final s in library.subscriptions)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Material(
              color: panel,
              borderRadius: BorderRadius.circular(14),
              child: ListTile(
                leading: ClipOval(child: Cover(track: s, size: 44)),
                title: Text(
                  '${s['name']}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: const Text(
                  'Открыть профиль исполнителя',
                  style: TextStyle(color: muted, fontSize: 12),
                ),
                onTap: () => openArtist(s),
                trailing: IconButton(
                  tooltip: 'Отписаться',
                  onPressed: () async {
                    library.subscriptions.remove(s);
                    await persist();
                  },
                  icon: const Icon(Icons.person_remove_outlined, color: muted),
                ),
              ),
            ),
          ),
      ],
    ),
    wide,
  );
  Widget profilePage(bool wide) => scroll(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        heading(
          'ВАША МЕДИАТЕКА',
          'Профиль',
          'Данные и музыка на этом устройстве',
        ),
        for (final item in [
          (
            3,
            Icons.download_done_rounded,
            'Загрузки',
            '${library.downloadTracks.length} треков без сети',
          ),
          (
            4,
            Icons.people_outline_rounded,
            'Подписки',
            '${library.subscriptions.length} исполнителей',
          ),
          (
            5,
            Icons.shield_outlined,
            'Перенос медиатеки',
            'Зашифрованный экспорт и импорт',
          ),
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Material(
              color: panel,
              borderRadius: BorderRadius.circular(16),
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 6,
                ),
                leading: Icon(item.$2, color: accent),
                title: Text(
                  item.$3,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                subtitle: Text(
                  item.$4,
                  style: const TextStyle(color: muted, fontSize: 12),
                ),
                trailing: const Icon(Icons.chevron_right_rounded, color: muted),
                onTap: () => go(item.$1),
              ),
            ),
          ),
      ],
    ),
    wide,
  );

  Widget syncPage(bool wide) => scroll(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        heading(
          'БЕЗ СОБСТВЕННОГО СЕРВЕРА',
          'Перенос медиатеки',
          'Ваши избранные треки, плейлисты и подписки',
        ),
        Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: panel,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.shield_outlined, color: accent, size: 29),
              const SizedBox(height: 18),
              const Text(
                'Зашифрованная копия',
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 10),
              const Text(
                'Экспорт скопирует зашифрованный текст. Передайте его на другое устройство и вставьте при импорте. Пароль передавайте отдельно. Импорт заменит текущую медиатеку; аудиофайлы не переносятся.',
                style: TextStyle(color: muted, height: 1.55),
              ),
              const SizedBox(height: 22),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  FilledButton.icon(
                    onPressed: busy ? null : () => sync(true),
                    icon: const Icon(Icons.north_east, size: 18),
                    label: const Text('Экспортировать'),
                  ),
                  OutlinedButton.icon(
                    onPressed: busy ? null : () => sync(false),
                    icon: const Icon(Icons.south_west, size: 18),
                    label: const Text('Импортировать'),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              const Text(
                'AES-256-GCM · PBKDF2-HMAC-SHA256',
                style: TextStyle(color: muted, fontSize: 11, letterSpacing: .5),
              ),
            ],
          ),
        ),
      ],
    ),
    wide,
  );
}

class InputPromptDialog extends StatefulWidget {
  const InputPromptDialog({
    super.key,
    required this.title,
    required this.hint,
    required this.secret,
    required this.initial,
    required this.lines,
  });
  final String title, hint, initial;
  final bool secret;
  final int lines;
  @override
  State<InputPromptDialog> createState() => _InputPromptDialogState();
}

class _InputPromptDialogState extends State<InputPromptDialog> {
  late final TextEditingController controller = TextEditingController(
    text: widget.initial,
  );
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: controller,
      obscureText: widget.secret,
      maxLines: widget.secret ? 1 : widget.lines,
      autofocus: true,
      decoration: InputDecoration(hintText: widget.hint),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Отмена'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, controller.text),
        child: const Text('Готово'),
      ),
    ],
  );
}

class PlaylistChoiceDialog extends StatelessWidget {
  const PlaylistChoiceDialog({super.key, required this.names});
  final List<String> names;
  @override
  Widget build(BuildContext context) => SimpleDialog(
    title: const Text('Добавить в плейлист'),
    children: [
      SimpleDialogOption(
        onPressed: () => Navigator.pop(context, -1),
        child: const Padding(
          padding: EdgeInsets.symmetric(vertical: 5),
          child: Row(
            children: [
              Icon(Icons.add_circle_outline, color: accent, size: 21),
              SizedBox(width: 12),
              Expanded(child: Text('Создать новый плейлист')),
            ],
          ),
        ),
      ),
      for (var i = 0; i < names.length; i++)
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context, i),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Text(names[i]),
          ),
        ),
    ],
  );
}

String formatTime(Duration d) {
  final seconds = d.inSeconds < 0 ? 0 : d.inSeconds;
  final hours = seconds ~/ 3600;
  final minutes = (seconds ~/ 60) % 60;
  final rest = seconds % 60;
  return hours > 0
      ? '$hours:${minutes.toString().padLeft(2, '0')}:${rest.toString().padLeft(2, '0')}'
      : '$minutes:${rest.toString().padLeft(2, '0')}';
}

class BrandMark extends StatelessWidget {
  const BrandMark({super.key, required this.size});
  final double size;
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        colors: [accent, sunsetRed, sunsetPink],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
      borderRadius: BorderRadius.circular(size * .31),
    ),
    child: Icon(
      Icons.graphic_eq_rounded,
      color: const Color(0xff371422),
      size: size * .66,
    ),
  );
}

class PlaylistCover extends StatelessWidget {
  const PlaylistCover({super.key});
  @override
  Widget build(BuildContext context) => Container(
    width: 48,
    height: 48,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(9),
      gradient: const LinearGradient(
        colors: [sunsetPink, sunsetWine],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
    ),
    child: const Icon(Icons.queue_music_rounded, color: Colors.white),
  );
}

class Cover extends StatelessWidget {
  const Cover({super.key, required this.track, required this.size});
  final Map<String, dynamic> track;
  final double size;
  @override
  Widget build(BuildContext context) {
    final image = '${track['thumbnail'] ?? ''}';
    final fallback = Container(
      color: const Color(0xff633344),
      child: const Icon(Icons.graphic_eq_rounded, color: Color(0xffffc6a1)),
    );
    final uri = Uri.tryParse(image);
    return ClipRRect(
      borderRadius: BorderRadius.circular(9),
      child: SizedBox(
        width: size,
        height: size,
        child: uri != null && uri.scheme == 'https'
            ? Image.network(
                image,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => fallback,
              )
            : fallback,
      ),
    );
  }
}

class PlayerControlsSheet extends StatelessWidget {
  const PlayerControlsSheet({
    super.key,
    required this.playback,
    required this.queue,
    required this.onOpenQueue,
  });
  final Playback playback;
  final PlayQueue queue;
  final VoidCallback onOpenQueue;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: AnimatedBuilder(
      animation: Listenable.merge([playback, queue]),
      builder: (context, _) {
        Widget control(
          IconData icon,
          String label,
          VoidCallback? action, {
          bool selected = false,
        }) => SizedBox(
          width: 88,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton.filledTonal(
                tooltip: label,
                onPressed: action,
                style: IconButton.styleFrom(
                  foregroundColor: selected ? accent : ink,
                  backgroundColor: panelLight,
                ),
                icon: Icon(icon),
              ),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: muted, fontSize: 11),
              ),
            ],
          ),
        );
        return SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: muted,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(height: 18),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 15,
                  children: [
                    control(
                      Icons.skip_previous_rounded,
                      'Назад',
                      queue.hasPrevious ? queue.previous : null,
                    ),
                    control(
                      Icons.skip_next_rounded,
                      'Далее',
                      queue.hasNext ? queue.next : null,
                    ),
                    control(
                      Icons.shuffle_rounded,
                      'Случайно',
                      queue.toggleShuffle,
                      selected: queue.shuffle,
                    ),
                    control(
                      queue.repeat == QueueRepeat.one
                          ? Icons.repeat_one_rounded
                          : Icons.repeat_rounded,
                      'Повтор',
                      queue.cycleRepeat,
                      selected: queue.repeat != QueueRepeat.off,
                    ),
                    control(Icons.queue_music_rounded, 'Очередь', () {
                      Navigator.pop(context);
                      onOpenQueue();
                    }),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    IconButton(
                      tooltip: playback.volume == 0
                          ? 'Включить звук'
                          : 'Выключить звук',
                      onPressed: () =>
                          playback.changeVolume(playback.volume == 0 ? 1 : 0),
                      icon: Icon(
                        playback.volume == 0
                            ? Icons.volume_off_rounded
                            : Icons.volume_up_rounded,
                      ),
                    ),
                    Expanded(
                      child: Slider(
                        value: playback.volume,
                        onChanged: playback.changeVolume,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

class PlayerBar extends StatelessWidget {
  const PlayerBar({
    super.key,
    required this.playback,
    required this.liked,
    required this.onLike,
    required this.compact,
    required this.queue,
    required this.onOpenQueue,
    required this.onOpen,
  });
  final Playback playback;
  final PlayQueue queue;
  final VoidCallback onOpenQueue, onOpen;
  final bool liked, compact;
  final VoidCallback onLike;
  Widget seekBar() => SliderTheme(
    data: SliderThemeData(
      trackHeight: 3,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
      activeTrackColor: accent,
      inactiveTrackColor: const Color(0xff55555f),
      thumbColor: accent,
      disabledActiveTrackColor: muted,
      disabledInactiveTrackColor: const Color(0xff3e3e48),
    ),
    child: Slider(
      value: playback.duration.inMilliseconds <= 0
          ? 0
          : (playback.position.inMilliseconds /
                    playback.duration.inMilliseconds)
                .clamp(0.0, 1.0),
      onChangeStart: playback.canSeek ? (_) => playback.beginSeek() : null,
      onChanged: playback.canSeek ? playback.previewSeek : null,
      onChangeEnd: playback.canSeek ? playback.endSeek : null,
    ),
  );
  Widget playButton() => IconButton.filled(
    tooltip: playback.playing ? 'Пауза' : 'Воспроизвести',
    onPressed: playback.loading ? null : playback.toggle,
    style: IconButton.styleFrom(
      backgroundColor: ink,
      foregroundColor: bg,
      disabledBackgroundColor: panelLight,
    ),
    icon: playback.loading
        ? const SizedBox(
            width: 17,
            height: 17,
            child: CircularProgressIndicator(strokeWidth: 2, color: accent),
          )
        : Icon(
            playback.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
            size: 25,
          ),
  );
  @override
  Widget build(BuildContext context) {
    final t = playback.current!;
    return GestureDetector(
      onTap: onOpen,
      behavior: HitTestBehavior.opaque,
      child: Container(
        decoration: const BoxDecoration(
          color: Color(0xff2a1924),
          border: Border(top: BorderSide(color: Color(0xff563344))),
        ),
        padding: EdgeInsets.fromLTRB(
          compact ? 14 : 24,
          compact ? 6 : 10,
          compact ? 14 : 24,
          compact ? 3 : 10,
        ),
        child: compact
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Cover(track: t, size: 44),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${t['title'] ?? ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                              ),
                            ),
                            Text(
                              '${t['artist'] ?? ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: muted,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: onLike,
                        icon: Icon(
                          liked ? Icons.favorite : Icons.favorite_border,
                          color: liked ? accent : muted,
                          size: 19,
                        ),
                      ),
                      playButton(),
                      IconButton(
                        tooltip: 'Управление плеером',
                        icon: const Icon(
                          Icons.tune_rounded,
                          color: muted,
                          size: 20,
                        ),
                        onPressed: () => showModalBottomSheet<void>(
                          context: context,
                          isScrollControlled: true,
                          backgroundColor: panel,
                          showDragHandle: false,
                          builder: (_) => PlayerControlsSheet(
                            playback: playback,
                            queue: queue,
                            onOpenQueue: onOpenQueue,
                          ),
                        ),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      Text(
                        formatTime(playback.position),
                        style: const TextStyle(color: muted, fontSize: 10),
                      ),
                      Expanded(child: SizedBox(height: 22, child: seekBar())),
                      Text(
                        formatTime(playback.duration),
                        style: const TextStyle(color: muted, fontSize: 10),
                      ),
                    ],
                  ),
                ],
              )
            : Row(
                children: [
                  SizedBox(
                    width: 240,
                    child: Row(
                      children: [
                        Cover(track: t, size: 54),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${t['title'] ?? ''}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${t['artist'] ?? ''}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: muted,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Нравится',
                          onPressed: onLike,
                          icon: Icon(
                            liked ? Icons.favorite : Icons.favorite_border,
                            color: liked ? accent : muted,
                            size: 19,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            IconButton(
                              tooltip: 'Случайный порядок',
                              onPressed: queue.toggleShuffle,
                              icon: Icon(
                                Icons.shuffle_rounded,
                                color: queue.shuffle ? accent : muted,
                                size: 20,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Предыдущий трек',
                              onPressed: queue.hasPrevious
                                  ? queue.previous
                                  : null,
                              icon: const Icon(Icons.skip_previous_rounded),
                            ),
                            playButton(),
                            IconButton(
                              tooltip: 'Следующий трек',
                              onPressed: queue.hasNext ? queue.next : null,
                              icon: const Icon(Icons.skip_next_rounded),
                            ),
                            IconButton(
                              tooltip: queue.repeat == QueueRepeat.off
                                  ? 'Повтор выключен'
                                  : queue.repeat == QueueRepeat.all
                                  ? 'Повтор всей очереди'
                                  : 'Повтор одного трека',
                              onPressed: queue.cycleRepeat,
                              icon: Icon(
                                queue.repeat == QueueRepeat.one
                                    ? Icons.repeat_one_rounded
                                    : Icons.repeat_rounded,
                                color: queue.repeat != QueueRepeat.off
                                    ? accent
                                    : muted,
                                size: 20,
                              ),
                            ),
                          ],
                        ),
                        Row(
                          children: [
                            Text(
                              formatTime(playback.position),
                              style: const TextStyle(
                                color: muted,
                                fontSize: 10,
                              ),
                            ),
                            Expanded(
                              child: SizedBox(height: 20, child: seekBar()),
                            ),
                            Text(
                              formatTime(playback.duration),
                              style: const TextStyle(
                                color: muted,
                                fontSize: 10,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 20),
                  SizedBox(
                    width: 150,
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: 'Очередь',
                          onPressed: onOpenQueue,
                          icon: const Icon(
                            Icons.queue_music_rounded,
                            color: muted,
                            size: 20,
                          ),
                        ),
                        IconButton(
                          tooltip: playback.volume == 0
                              ? 'Включить звук'
                              : 'Выключить звук',
                          onPressed: () => playback.changeVolume(
                            playback.volume == 0 ? 1 : 0,
                          ),
                          icon: Icon(
                            playback.volume == 0
                                ? Icons.volume_off_rounded
                                : Icons.volume_up_rounded,
                            color: muted,
                            size: 19,
                          ),
                        ),
                        Expanded(
                          child: SliderTheme(
                            data: SliderThemeData(
                              trackHeight: 3,
                              thumbShape: const RoundSliderThumbShape(
                                enabledThumbRadius: 4,
                              ),
                              activeTrackColor: accent,
                              inactiveTrackColor: const Color(0xff55555f),
                              thumbColor: accent,
                            ),
                            child: Slider(
                              value: playback.volume,
                              onChanged: playback.changeVolume,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
