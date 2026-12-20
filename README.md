# Groove

A Flutter music player for Android and Windows. Build a queue, start a radio session from several tracks, or move a playlist between devices. The library lives on the device.

[Руководство на русском](README_RU.md) · [Playback](lib/playback.dart) · [Queue](lib/play_queue.dart) · [Radio](lib/radio_station.dart)

## How it works

- A track keeps its identity when its temporary stream URL expires. The resolver refreshes links and can prefetch the next item.
- The queue tracks individual entries, so removing one copy of a song keeps another copy playing. Shuffle, repeat and manual skips have separate transitions.
- Android uses Chaquopy for the Python bridge and audio_service for lock-screen controls. Windows runs helper processes. Both use media_kit for playback.
- An encrypted backup transfers a library. Playlist sharing exports a smaller set of metadata. Local audio files stay on the original device.

## Run the tests

Use Flutter 3.35.7 and Python 3.12. The project retains `volnaya` as its Dart package name.

```sh
flutter pub get
flutter test
python -m unittest discover -s test -p "*_test.py"
```

The unit tests cover queue transitions, pagination, playback, stream selection, library transfer and the Python radio service. Device tests are in [integration_test](integration_test).

## Build

Windows needs the Visual Studio C++ desktop workload. Install yt-dlp on PATH or place it beside the executable. For artist pages, lyrics and radio, build the Python helper in an isolated Python environment.

```powershell
flutter build windows --release
python -m pip install -r tools/requirements-radio.txt
python -m PyInstaller --noconfirm --onefile --name volnaya-radio --collect-all ytmusicapi --paths android/app/src/main/python tools/radio_entry.py
```

Copy `dist/volnaya-radio.exe` beside `Groove.exe`. Keep the whole Flutter release folder together.

For Android, install the Android SDK and JDK and run `./tools/build_android_release.ps1` in PowerShell. The script targets ARM64 and the current Gradle configuration uses a development signature. Configure your own signing key before distributing a release.

## Limitations

Search, radio and lyrics depend on external services that may change. Use only media you have permission to play or download. Local storage is separate from the encrypted export. Keep the backup password safe.
