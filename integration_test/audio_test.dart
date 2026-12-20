import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:volnaya/playback.dart';
import 'package:volnaya/main.dart';
import 'package:volnaya/play_queue.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  testWidgets('Windows audio backend reports duration and seeks local audio', (
    tester,
  ) async {
    final path = Platform.environment['VOLNAYA_TEST_WAV'];
    expect(path, isNotNull);
    final player = Playback(PluginAudioBackend());
    final queue = PlayQueue(player, (_) async {});
    await player.play(
      {'id': 'fixture', 'url': 'fixture'},
      () async => throw StateError('expected local file'),
      localPath: path,
    );
    expect(player.error, isNull);
    for (var i = 0; i < 40 && player.duration == Duration.zero; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(player.duration.inSeconds, greaterThanOrEqualTo(7));
    await player.backend.pause();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: PlayerBar(
              playback: player,
              liked: false,
              onLike: () {},
              compact: true,
              queue: queue,
              onOpenQueue: () {},
              onOpen: () {},
            ),
          ),
        ),
      ),
    );
    final slider = find.byType(Slider).first;
    final bar = tester.getRect(slider);
    await tester.tapAt(Offset(bar.left + bar.width * .5, bar.center.dy));
    await tester.pump(const Duration(seconds: 1));
    final actual = await player.backend.getPosition();
    expect(actual, isNotNull);
    expect(actual!.inMilliseconds, inInclusiveRange(3500, 4500));
    queue.dispose();
    player.dispose();
  });
  testWidgets('queue advances when a local track completes', (tester) async {
    final path = Platform.environment['VOLNAYA_TEST_WAV']!;
    final player = Playback(PluginAudioBackend());
    final started = <String>[];
    final queue = PlayQueue(player, (track) async {
      started.add(track['id'] as String);
      await player.play(
        track,
        () async => throw StateError('expected local file'),
        localPath: path,
      );
    });
    await queue.start([
      {'id': 'first'},
      {'id': 'second'},
    ], 0);
    for (var i = 0; i < 40 && player.duration == Duration.zero; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(player.duration.inSeconds, greaterThanOrEqualTo(7));
    await player.backend.seek(const Duration(milliseconds: 7500));
    for (var i = 0; i < 50 && queue.index == 0; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(queue.index, 1);
    expect(started, ['first', 'second']);
    queue.dispose();
    player.dispose();
  });
}
