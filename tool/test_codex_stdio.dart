// Standalone contract test: dart tool/test_codex_stdio.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../lib/kernel/codex/codex_process_transport.dart';

void check(bool condition, String failure) {
  if (!condition) throw StateError(failure);
}

Future<void> main(List<String> args) async {
  if (args.contains('--fixture')) {
    final request = jsonDecode(
      await stdin.transform(utf8.decoder).transform(const LineSplitter()).first,
    ) as Map<String, dynamic>;
    stderr.write('process diagnostics are not RPC messages');
    stdout.write('{"method":"event","params":{"text":"');
    await stdout.flush();
    stdout.writeln('测试"}}');
    stdout.writeln(
      jsonEncode({
        'id': request['id'],
        'result': {'ok': true},
      }),
    );
    await stdout.flush();
    return;
  }
  final process = await Process.start(Platform.resolvedExecutable, [
    Platform.script.toFilePath(),
    '--fixture',
  ]);
  final transport = CodexProcessTransport(process);
  final frames = transport.messages.toList();
  transport.write({'id': 100, 'method': 'probe'});
  final actual = await frames.timeout(const Duration(seconds: 10));
  check(actual.length == 2, 'expected two frames, not stderr');
  check(
    (actual[0]['params'] as Map)['text'] == '测试',
    'split Unicode frame lost',
  );
  check(actual[1]['id'] == 100, 'response id was not preserved');
  check(await transport.exitCode == 0, 'unexpected fixture exit');
}
