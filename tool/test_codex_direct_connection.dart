// Runs on a standalone Dart SDK without Flutter package resolution.
// ignore_for_file: avoid_relative_lib_imports

import 'dart:async';
import 'dart:convert';

import '../lib/kernel/codex_direct/connection.dart';

Future<void> main() async {
  final stdout = StreamController<List<int>>();
  final methods = <String>[];
  var terminated = 0;
  final connection = await connectCodexHost(
    stdout: stdout.stream,
    send: (bytes) {
      final message = jsonDecode(utf8.decode(bytes)) as Map;
      final method = message['method'] as String;
      methods.add(method);
      if (method == 'initialize') {
        stdout.add(
          utf8.encode(
            '${jsonEncode({
              'id': message['id'],
              'result': {'userAgent': 'codex/0.177.3'},
            })}\n',
          ),
        );
      }
    },
    terminate: () async {
      terminated++;
      await stdout.close();
    },
    onEvent: (_) {},
    onServerRequest: (_) {},
  );
  check(methods.join(',') == 'initialize,initialized', 'handshake before RPCs');
  await Future.wait([connection.close(), connection.close()]);
  check(terminated == 1, 'disconnect is idempotent');

  final second = StreamController<List<int>>();
  var badTerminated = false;
  try {
    await connectCodexHost(
      stdout: second.stream,
      send: (_) => second.add(utf8.encode('{"id":1,"result":{}}\n')),
      terminate: () async {
        badTerminated = true;
        await second.close();
      },
      onEvent: (_) {},
      onServerRequest: (_) {},
    );
    throw StateError('Invalid handshake was accepted.');
  } on Exception {
    check(badTerminated, 'bad handshake shuts down project process');
  }
}

void check(bool ok, String message) {
  if (!ok) throw StateError(message);
}
