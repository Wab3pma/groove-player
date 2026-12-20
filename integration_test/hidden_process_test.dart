import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:volnaya/native_process.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Windows helper hides console and preserves pipes and Unicode', (
    tester,
  ) async {
    final python = Platform.environment['VOLNAYA_TEST_PYTHON']!;
    const script =
        'import sys,ctypes,json; sys.stdin.reconfigure(encoding="utf-8"); x=sys.stdin.read(); print(json.dumps({"console":ctypes.windll.kernel32.GetConsoleWindow(),"input":x,"arg":sys.argv[1]})); print("diagnostic",file=sys.stderr); sys.exit(7)';
    final process = await NativeProcess.start(python, [
      '-c',
      script,
      'аргумент с пробелами',
    ]);
    process.stdin.write('привет');
    await process.stdin.close();
    final output = process.stdout.transform(utf8.decoder).join();
    final error = process.stderr.transform(utf8.decoder).join();
    expect(await process.exitCode, 7);
    final value = jsonDecode(await output) as Map<String, dynamic>;
    expect(value['console'], 0);
    expect(value['input'], 'привет');
    expect(value['arg'], 'аргумент с пробелами');
    expect((await error).trim(), 'diagnostic');
  });
}
