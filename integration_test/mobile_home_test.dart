import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:volnaya/core.dart';
import 'package:volnaya/main.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  testWidgets('mobile navigation, search reset and queue playlist', (
    tester,
  ) async {
    final dir = await Directory.systemTemp.createTemp('groove-mobile-test-');
    final library = Library(directory: dir);
    await library.load();
    library.likes.addAll([
      {
        'id': 'A0000000001',
        'title': 'Песня один',
        'artist': 'Артист',
        'url': 'https://www.youtube.com/watch?v=A0000000001',
      },
      {
        'id': 'B0000000001',
        'title': 'Песня два',
        'artist': 'Артист',
        'url': 'https://www.youtube.com/watch?v=B0000000001',
      },
    ]);
    await library.save();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Home(libraryDirectory: dir),
      ),
    );
    for (var i = 0; i < 50 && find.text('Профиль').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Профиль'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'home');
    await tester.tap(find.text('Профиль'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Загрузки'), findsOneWidget);
    expect(find.text('Подписки'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'profile');
    await tester.tap(find.text('Главная'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(TextField).first, 'тестовый запрос');
    await tester.tap(find.byTooltip('Найти'));
    await tester.pump();
    expect(find.text('Результаты'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'search');
    await tester.tap(find.text('Главная'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Результаты'), findsNothing);
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller!.text,
      isEmpty,
    );
    expect(tester.takeException(), isNull, reason: 'reset');
    await tester.tap(find.text('Любимое'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byTooltip('Действия с треком').first);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Добавить в очередь'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull, reason: 'mini player');
    await tester.tap(find.byTooltip('Управление плеером'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull, reason: 'controls sheet');
    await tester.tap(find.byTooltip('Очередь'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull, reason: 'queue');
    expect(find.text('Скачать все'), findsOneWidget);
    await tester.tap(find.text('В плейлист'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Создать новый плейлист'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byType(TextField).last, 'Из очереди');
    await tester.tap(find.text('Готово'));
    await tester.pump(const Duration(milliseconds: 500));
    final saved = Library(directory: dir);
    await saved.load();
    expect(saved.playlists.single['name'], 'Из очереди');
    expect(
      (saved.playlists.single['tracks'] as List).single['id'],
      'A0000000001',
    );
    await tester.tap(find.byTooltip('Действия с треком').last);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Добавить в очередь'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byTooltip('Управление плеером'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byTooltip('Очередь'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('В плейлист'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Из очереди').last);
    await tester.pump(const Duration(milliseconds: 500));
    final updated = Library(directory: dir);
    await updated.load();
    expect((updated.playlists.single['tracks'] as List).map((t) => t['id']), [
      'A0000000001',
      'B0000000001',
    ]);

    await tester.tap(find.text('Плейлисты'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byTooltip('Действия с плейлистом'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Поделиться плейлистом'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byType(TextField).last, 'test-password-123');
    await tester.tap(find.text('Готово'));
    await tester.pump(const Duration(milliseconds: 400));
    for (
      var i = 0;
      i < 150 &&
          find.text('Копия плейлиста в буфере обмена').evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Копия плейлиста в буфере обмена'), findsOneWidget);
    final clipboard = await Clipboard.getData(Clipboard.kTextPlain);
    expect(clipboard?.text, isNotEmpty);
    await tester.tap(find.byTooltip('Импортировать плейлист'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byType(TextField).last, clipboard!.text!);
    await tester.tap(find.text('Готово'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byType(TextField).last, 'test-password-123');
    await tester.tap(find.text('Готово'));
    await tester.pump(const Duration(milliseconds: 400));
    for (
      var i = 0;
      i < 150 && find.text('Плейлист «Из очереди» добавлен').evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Плейлист «Из очереди» добавлен'), findsOneWidget);
    final imported = Library(directory: dir);
    await imported.load();
    expect(imported.likes.length, 2);
    expect(imported.playlists.length, 2);
    expect((imported.playlists.last['tracks'] as List).map((t) => t['id']), [
      'A0000000001',
      'B0000000001',
    ]);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
