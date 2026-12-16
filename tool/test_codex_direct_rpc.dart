// Runs on a standalone Dart SDK without Flutter package resolution.
// ignore_for_file: avoid_relative_lib_imports

import 'dart:async';
import 'dart:convert';

import '../lib/kernel/codex_direct/rpc.dart';

Future<void> main() async {
  final output = StreamController<List<int>>(sync: true);
  final requests = <Map<String, Object?>>[];
  final events = <Map<String, Object?>>[];
  final serverRequests = <Map<String, Object?>>[];
  final rpc = CodexDirectRpc(
    stdout: output.stream,
    send: (bytes) => requests.add(
      (jsonDecode(utf8.decode(bytes)) as Map).cast<String, Object?>(),
    ),
    onEvent: events.add,
    onServerRequest: serverRequests.add,
  );
  final f1 = rpc.request('model/list', {'limit': 2});
  final f2 = rpc.request('account/read', {});
  check(requests.length == 2, 'each request written exactly once');
  final one = requests[0]['id'];
  final two = requests[1]['id'];
  final data = utf8.encode(
    '{"id":$two,"result":{"type":"账号"}}\r\n'
    '{"method":"notice","params":{"text":"好"}}\n'
    '{"id":"approval","method":"item/commandExecution/requestApproval"}\n'
    '{"id":$one,"result":{"data":[]}}\n',
  );
  for (final byte in data) {
    output.add([byte]);
  }
  check((await f1)['data'] is List, 'first call gets its own result');
  check((await f2)['type'] == '账号', 'multibyte input decoded intact');
  check(events.single['method'] == 'notice', 'notification not a response');
  check(serverRequests.single['id'] == 'approval', 'approval not a response');
  rpc.reply('approval', {'decision': 'decline'});
  check(requests.last['id'] == 'approval', 'server request ID echoed exactly');
  final lost = rpc.request('turn/start', {});
  final failed = errorOf(lost);
  await output.close();
  check(
    await failed is CodexDirectRpcException,
    'pending request fails on EOF',
  );
  check(
    await errorOf(rpc.request('turn/start', {})) is CodexDirectRpcException,
    'closed transport refuses writes',
  );
  check(
    requests.where((m) => m['method'] == 'turn/start').length == 1,
    'ambiguous turn not replayed',
  );

  final hostile = StreamController<List<int>>(sync: true);
  final bounded = CodexDirectRpc(
    stdout: hostile.stream,
    send: (_) {},
    onEvent: (_) {},
    onServerRequest: (_) {},
    maxLineBytes: 64,
  );
  final oversized = errorOf(bounded.request('test', {}));
  hostile.add(List.filled(65, 65));
  check(
    await oversized is CodexDirectRpcException,
    'oversize fails before newline',
  );
  await hostile.close();
}

Future<Object?> errorOf(Future<Object?> future) async {
  try {
    await future;
    return null;
  } on Object catch (error) {
    return error;
  }
}

void check(bool ok, String message) {
  if (!ok) throw StateError(message);
}
