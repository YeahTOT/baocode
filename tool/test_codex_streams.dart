import 'dart:async';
import 'dart:convert';

import '../lib/kernel/codex/codex_process_transport.dart';
import '../lib/kernel/codex/codex_rpc.dart';
import 'test_codex_rpc.dart' show check, fails;

Future<void> main() async {
  final out = StreamController<List<int>>();
  final err = StreamController<List<int>>();
  final exit = Completer<int>();
  final writes = <List<int>>[];
  var closes = 0;
  final wire = CodexProcessTransport.streams(
    stdout: out.stream,
    stderr: err.stream,
    exitCode: exit.future,
    sendBytes: writes.add,
    terminate: () => closes++,
  );
  final rpc = CodexRpc(wire);
  final call = rpc.request('echo', {'text': '你好'});
  final written = utf8.decode(writes.single);
  check(written.endsWith('\n'), 'The remote peer needs a whole JSONL frame');
  final id = (jsonDecode(written) as Map)['id'];
  final bytes = utf8.encode('{"id":$id,"result":{"text":"你好"}}\n');
  for (final byte in bytes) {
    out.add([byte]);
  }
  err.add([0xff]);
  check((await call)['text'] == '你好', 'Remote chunks corrupted a UTF-8 frame');
  final lost = fails(rpc.request('turn/start', const {}));
  exit.complete(-1);
  await out.close();
  await err.close();
  check(await lost, 'Lost remote process left a request pending');
  check(writes.length == 2, 'Replayed the pending mutation');
  wire.close();
  check(closes == 1, 'Transport termination must be idempotent');
  check(await wire.exitCode == -1, 'Lost remote process status was discarded');
}
