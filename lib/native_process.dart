import 'dart:io';

/// Runs a console helper without displaying a console in the Windows GUI app.
class NativeProcess {
  static Future<Process> start(String executable, List<String> args) async {
    if (!Platform.isWindows) return Process.start(executable, args);
    final helper = File(
      '${File(Platform.resolvedExecutable).parent.path}\\volnaya_hidden.exe',
    );
    if (!await helper.exists()) {
      throw StateError(
        'Не найден компонент volnaya_hidden.exe рядом с приложением',
      );
    }
    return Process.start(helper.path, [executable, ...args]);
  }
}
