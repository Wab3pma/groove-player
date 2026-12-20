import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:volnaya/core.dart';

void main() {
  test(
    'playlist transfer shares only playlist metadata and rejects other backups',
    () async {
      final playlist = <String, dynamic>{
        'name': 'Сборник',
        'tracks': [
          {
            'id': 'abc',
            'url': 'https://youtube.com/watch?v=abc',
            'title': 'Песня',
            'duration': 125,
            'localPath': 'private/audio.mp3',
          },
        ],
        'privateNote': 'secret',
      };
      const password = 'secure password';
      final encrypted = await PlaylistTransfer.seal(playlist, password);
      expect(encrypted, isNot(contains('Сборник')));
      final restored = await PlaylistTransfer.open(encrypted, password);
      expect(restored['name'], 'Сборник');
      final track = (restored['tracks'] as List).single as Map;
      expect(track['title'], 'Песня');
      expect(track['duration'], 125);
      expect(track.containsKey('localPath'), false);
      expect(restored.containsKey('privateNote'), false);
      await expectLater(
        PlaylistTransfer.open(encrypted, 'incorrect password'),
        throwsA(anything),
      );
      await expectLater(Vault.open(encrypted, password), throwsFormatException);
      final libraryBackup = await Vault.seal({
        'version': 1,
        'likes': [],
        'subscriptions': [],
        'playlists': [],
      }, password);
      await expectLater(
        PlaylistTransfer.open(libraryBackup, password),
        throwsFormatException,
      );
      final invalid = await Vault.seal({
        'type': 'groove-playlist',
        'version': 1,
        'playlist': {
          'name': 'bad',
          'tracks': [1],
        },
      }, password);
      await expectLater(
        PlaylistTransfer.open(invalid, password),
        throwsFormatException,
      );
      await expectLater(
        PlaylistTransfer.seal({
          'name': 'bad',
          'tracks': [
            {'id': 'x', 'url': 'file:///private/audio.mp3'},
          ],
        }, password),
        throwsFormatException,
      );
    },
  );
  test(
    'encrypted backup round trips, rejects wrong password and tampering',
    () async {
      final original = {
        'version': 1,
        'likes': [
          {'id': 'a', 'url': 'https://example.com/a'},
        ],
        'subscriptions': [],
        'playlists': [],
      };
      final sealed = await Vault.seal(original, 'a strong passphrase');
      expect(sealed, isNot(contains('example.com')));
      expect(await Vault.open(sealed, 'a strong passphrase'), original);
      await expectLater(
        Vault.open(sealed, 'incorrect password'),
        throwsA(anything),
      );
      final tampered = jsonDecode(sealed) as Map<String, dynamic>;
      final bytes = base64Decode(tampered['data'] as String);
      bytes[0] ^= 1;
      tampered['data'] = base64Encode(bytes);
      await expectLater(
        Vault.open(jsonEncode(tampered), 'a strong passphrase'),
        throwsA(anything),
      );
    },
  );
  test('invalid library does not replace current state', () {
    final library = Library()
      ..likes = [
        {'id': 'existing', 'url': 'https://example.com'},
      ];
    expect(
      () => library.restore({
        'likes': [],
        'subscriptions': [],
        'playlists': [
          {
            'name': 'bad',
            'tracks': [1],
          },
        ],
      }),
      throwsFormatException,
    );
    expect(library.likes.single['id'], 'existing');
  });
  test(
    'renaming preserves the existing library and prefers a newer one',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'groove-library-test-',
      );
      try {
        final legacy = await Directory(
          '${root.path}${Platform.pathSeparator}volnaya',
        ).create();
        final preferred = await Directory(
          '${root.path}${Platform.pathSeparator}Groove',
        ).create();
        await File(
          '${legacy.path}${Platform.pathSeparator}library.json',
        ).writeAsString('{}');
        expect(
          (await selectDataDirectory(preferred, legacy)).path,
          legacy.path,
        );
        await File(
          '${preferred.path}${Platform.pathSeparator}library.json',
        ).writeAsString('{}');
        expect(
          (await selectDataDirectory(preferred, legacy)).path,
          preferred.path,
        );
      } finally {
        await root.delete(recursive: true);
      }
    },
  );
}
