// Runs on a standalone Dart SDK without Flutter package resolution.
// ignore_for_file: avoid_relative_lib_imports

import 'dart:async';
import 'dart:convert';

import '../lib/kernel/codex_direct/history.dart';
import '../lib/kernel/codex_direct/rpc.dart';

Future<void> main() async {
  final stdout = StreamController<List<int>>();
  Map? last;
  final rpc = CodexDirectRpc(
    stdout: stdout.stream,
    send: (bytes) {
      final message = jsonDecode(utf8.decode(bytes)) as Map;
      last = message['params'] as Map;
      final response = {
        'data': [
          {
            'turnId': 'turn',
            'item': {'id': 'a', 'type': 'agentMessage', 'text': 'newer'},
          },
          {
            'turnId': 'turn',
            'item': {
              'id': 'b',
              'type': 'commandExecution',
              'command': 'not text',
            },
          },
          {
            'turnId': 'turn',
            'item': {
              'id': 'c',
              'type': 'userMessage',
              'content': [
                {'type': 'text', 'text': 'older'},
                {'type': 'image', 'url': 'does-not-get-read'},
              ],
            },
          },
        ],
        'nextCursor': 'older-page',
      };
      stdout.add(
        utf8.encode(
          '${jsonEncode({'id': message['id'], 'result': response})}\n',
        ),
      );
    },
    onEvent: (_) {},
    onServerRequest: (_) {},
  );
  final page = await readCodexTextHistory(rpc, 'owned');
  check(
    last?['threadId'] == 'owned' &&
        last?['deferOutput'] == true &&
        last?['sortDirection'] == 'desc' &&
        (last?['limit'] as int) <= 64,
    'history is bound, defers output, and loads newest first with a limit',
  );
  check(
    page.messages.map((m) => m.text).join(',') == 'older\n[1 image],newer',
    'show text in chronological order',
  );
  check(page.nextCursor == 'older-page', 'opaque cursor retained');
  try {
    await readCodexTextHistory(rpc, 'owned', cursor: 'older-page');
    throw StateError('repeated cursor accepted');
  } on CodexDirectRpcException {
    // Expected.
  }
  rpc.close();
  await stdout.close();
}

void check(bool ok, String message) {
  if (!ok) throw StateError(message);
}
