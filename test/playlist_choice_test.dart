import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:volnaya/main.dart';

void main() {
  testWidgets('playlist picker offers create even with no playlists', (
    tester,
  ) async {
    int? choice;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                choice = await showDialog<int>(
                  context: context,
                  builder: (_) => const PlaylistChoiceDialog(names: []),
                );
              },
              child: const Text('Открыть'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Открыть'));
    await tester.pumpAndSettle();
    expect(find.text('Создать новый плейлист'), findsOneWidget);
    await tester.tap(find.text('Создать новый плейлист'));
    await tester.pumpAndSettle();
    expect(choice, -1);
  });
  testWidgets('playlist picker returns selected existing playlist', (
    tester,
  ) async {
    int? choice;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                choice = await showDialog<int>(
                  context: context,
                  builder: (_) =>
                      const PlaylistChoiceDialog(names: ['Один', 'Два']),
                );
              },
              child: const Text('Открыть'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Открыть'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Два'));
    await tester.pumpAndSettle();
    expect(choice, 1);
  });
}
