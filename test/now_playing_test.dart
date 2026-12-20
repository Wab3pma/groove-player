import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:volnaya/audio_source.dart';
import 'package:volnaya/main.dart';
import 'package:volnaya/now_playing.dart';
import 'package:volnaya/playback.dart';
import 'package:volnaya/play_queue.dart';
import 'playback_test.dart' show FakeBackend;

Map<String, dynamic> track(String id, String title) => {
  'id': id,
  'title': title,
  'artist': 'Исполнитель',
  'url': 'https://www.youtube.com/watch?v=$id',
  'duration': 180,
};

void main() {
  testWidgets('fullscreen player keeps lyrics matched to the current track', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(300, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final backend = FakeBackend()..playCompleter.complete();
    final playback = Playback(backend);
    final queue = PlayQueue(
      playback,
      (t) => playback.play(
        t,
        () async => AudioSource('https://example.com/audio'),
      ),
    );
    final oldLyrics = Completer<Map<String, dynamic>>();
    await queue.start([
      track('A0000000001', 'Первый'),
      track('B0000000001', 'Второй'),
    ], 0);
    await tester.pumpWidget(
      MaterialApp(
        home: NowPlayingPage(
          playback: playback,
          queue: queue,
          isLiked: (_) => false,
          onLike: (_) async {},
          onAddToPlaylist: (_) async {},
          onOpenQueue: () {},
          fetchLyrics: (id) => id == 'A0000000001'
              ? oldLyrics.future
              : Future.value({'lyrics': 'Текст второго', 'source': 'Источник'}),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Первый'), findsOneWidget);
    await tester.tap(find.text('Текст'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await queue.next();
    await tester.pump();
    await tester.pump();
    expect(find.text('Второй'), findsOneWidget);
    expect(find.text('Текст второго'), findsOneWidget);
    oldLyrics.complete({'lyrics': 'Устаревший текст'});
    await tester.pump();
    expect(find.text('Устаревший текст'), findsNothing);
    expect(find.text('Текст второго'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    queue.dispose();
    playback.dispose();
  });

  testWidgets('lyrics follow position and seek in both directions', (
    tester,
  ) async {
    final backend = FakeBackend()..playCompleter.complete();
    final playback = Playback(backend);
    final queue = PlayQueue(
      playback,
      (t) => playback.play(
        t,
        () async => AudioSource('https://example.com/audio'),
      ),
    );
    await queue.start([track('A0000000001', 'Первый')], 0);
    await tester.pumpWidget(
      MaterialApp(
        home: NowPlayingPage(
          playback: playback,
          queue: queue,
          isLiked: (_) => false,
          onLike: (_) async {},
          onAddToPlaylist: (_) async {},
          onOpenQueue: () {},
          fetchLyrics: (_) async => {
            'lyrics': 'First\nSecond',
            'source': 'test',
            'lines': [
              {'text': 'First', 'startMs': 1000},
              {'text': 'Second', 'startMs': 3000},
            ],
          },
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Текст'));
    await tester.pumpAndSettle();
    Color? textColor(String text) =>
        tester.widget<Text>(find.text(text)).style?.color;
    backend.positionEvents.add(const Duration(seconds: 2));
    await tester.pump();
    expect(textColor('First'), const Color(0xfffff4ee));
    final inactive = textColor('Second');
    backend.positionEvents.add(const Duration(seconds: 4));
    await tester.pump();
    expect(textColor('First'), inactive);
    expect(textColor('Second'), const Color(0xfffff4ee));
    backend.positionEvents.add(const Duration(seconds: 2));
    await tester.pump();
    expect(textColor('First'), const Color(0xfffff4ee));
    await tester.pumpWidget(const SizedBox.shrink());
    queue.dispose();
    playback.dispose();
  });

  testWidgets('player bar opens fullscreen when track area is tapped', (
    tester,
  ) async {
    final backend = FakeBackend()..playCompleter.complete();
    final playback = Playback(backend);
    final queue = PlayQueue(playback, (_) async {});
    await playback.play(
      track('A0000000001', 'Тестовый трек'),
      () async => AudioSource('https://example.com/audio'),
    );
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlayerBar(
            playback: playback,
            liked: false,
            onLike: () {},
            compact: true,
            queue: queue,
            onOpenQueue: () {},
            onOpen: () => opened++,
          ),
        ),
      ),
    );
    await tester.tap(find.text('Тестовый трек'));
    expect(opened, 1);
    await tester.tap(find.byTooltip('Воспроизвести'));
    expect(opened, 1);
    await tester.tap(find.byTooltip('Управление плеером'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.shuffle_rounded), findsOneWidget);
    expect(find.byIcon(Icons.queue_music_rounded), findsOneWidget);
    expect(opened, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    queue.dispose();
    playback.dispose();
  });

  testWidgets('fullscreen player shows an error and can retry playback', (
    tester,
  ) async {
    final backend = FakeBackend()..playCompleter.complete();
    final playback = Playback(backend);
    var attempts = 0;
    final queue = PlayQueue(
      playback,
      (t) => playback.play(t, () async {
        if (++attempts == 1) throw StateError('Нет сети');
        return AudioSource('https://example.com/audio');
      }),
    );
    await queue.start([track('A0000000001', 'Первый')], 0);
    await tester.pumpWidget(
      MaterialApp(
        home: NowPlayingPage(
          playback: playback,
          queue: queue,
          isLiked: (_) => false,
          onLike: (_) async {},
          onAddToPlaylist: (_) async {},
          onOpenQueue: () {},
          fetchLyrics: (_) async => {'lyrics': null},
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('Нет сети'), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('Повторить воспроизведение'));
    await tester.tap(find.byTooltip('Повторить воспроизведение'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(playback.error, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    queue.dispose();
    playback.dispose();
  });
}
