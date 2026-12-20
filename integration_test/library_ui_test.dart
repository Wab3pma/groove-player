import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:volnaya/core.dart';
import 'package:volnaya/main.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  testWidgets('legacy subscription opens artist profile and an album', (
    tester,
  ) async {
    final root = Platform.environment['VOLNAYA_TEST_DIR']!;
    final dir = await Directory(
      '$root${Platform.pathSeparator}artist-${DateTime.now().microsecondsSinceEpoch}',
    ).create(recursive: true);
    final lib = Library(directory: dir);
    await lib.load();
    lib.subscriptions.add({'name': 'Rick Astley', 'url': ''});
    await lib.save();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Home(libraryDirectory: dir),
      ),
    );
    for (var i = 0; i < 40 && find.text('Подписки').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(find.text('Подписки').first);
    await tester.pumpAndSettle();
    expect(find.text('Rick Astley'), findsOneWidget);
    await tester.tap(find.text('Rick Astley'));
    await tester.pump();
    for (
      var i = 0;
      i < 300 && find.text('Популярные треки').evaluate().isEmpty;
      i++
    ) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Популярные треки'), findsOneWidget);
    expect(find.text('Альбомы и синглы'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500));
    final saved = Library(directory: dir);
    await saved.load();
    expect(saved.subscriptions.single['artistId'], isNotNull);
    final allAlbums = find.text('Все альбомы');
    await tester.ensureVisible(allAlbums);
    await tester.tap(allAlbums);
    await tester.pump();
    for (var i = 0; i < 300 && find.byType(ListTile).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(ListTile), findsWidgets);
    await tester.tap(find.byType(ListTile).first);
    await tester.pump();
    for (var i = 0; i < 300 && find.text('РЕЛИЗ').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('РЕЛИЗ'), findsOneWidget);
    await tester.tap(find.text('К каталогу'));
    await tester.pumpAndSettle();
    expect(find.byType(ListTile), findsWidgets);
    await tester.tap(find.text('К исполнителю'));
    await tester.pumpAndSettle();
    final album = find.text('Are We There Yet?').first;
    await tester.ensureVisible(album);
    await tester.pumpAndSettle();
    await tester.tap(album);
    await tester.pump();
    for (var i = 0; i < 300 && find.text('РЕЛИЗ').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('РЕЛИЗ'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('new playlist can be created when adding a liked track', (
    tester,
  ) async {
    final root = Platform.environment['VOLNAYA_TEST_DIR']!;
    final dir = await Directory(
      '$root${Platform.pathSeparator}playlist-${DateTime.now().microsecondsSinceEpoch}',
    ).create(recursive: true);
    final lib = Library(directory: dir);
    await lib.load();
    lib.likes.add({
      'id': 'dQw4w9WgXcQ',
      'title': 'Тестовый трек',
      'artist': 'Rick Astley',
      'url': 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
    });
    await lib.save();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Home(libraryDirectory: dir),
      ),
    );
    for (var i = 0; i < 40 && find.text('Любимое').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(find.text('Любимое').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Действия с треком').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Добавить в плейлист'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Создать новый плейлист'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Новый тестовый');
    await tester.tap(find.text('Готово'));
    await tester.pumpAndSettle();
    expect(find.text('Плейлист создан, трек добавлен'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    final saved = Library(directory: dir);
    await saved.load();
    expect(saved.playlists.single['name'], 'Новый тестовый');
    expect(
      (saved.playlists.single['tracks'] as List).single['id'],
      'dQw4w9WgXcQ',
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
