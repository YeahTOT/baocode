import 'dart:async';

import '../lib/kernel/codex/codex_rpc.dart';
import '../lib/kernel/codex/codex_transport.dart';

final class FakeWire implements CodexTransport {
  final input = StreamController<Map<String, Object?>>();
  final writes = <Map<String, Object?>>[];
  @override
  Stream<Map<String, Object?>> get messages => input.stream;
  @override
  void write(Map<String, Object?> message) => writes.add(message);
  @override
  void close() {
    unawaited(input.close());
  }
}

void check(bool condition, String message) {
  if (!condition) throw StateError(message);
}

Future<bool> fails(Future<Object?> call) async {
  try {
    await call;
    return false;
  } on Object {
    return true;
  }
}

Future<void> main() async {
  final wire = FakeWire();
  final rpc = CodexRpc(wire);
  final a = rpc.request('first', const {});
  final b = rpc.request('second', const {});
  wire.input
    ..add({
      'id': wire.writes[1]['id'],
      'result': {'tag': 'b'},
    })
    ..add({
      'id': wire.writes[0]['id'],
      'result': {'tag': 'a'},
    });
  check(
    (await a)['tag'] == 'a' && (await b)['tag'] == 'b',
    'RPC order mismatch',
  );
  final rejected = fails(rpc.request('rejected', const {}));
  wire.input.add({
    'id': wire.writes.last['id'],
    'error': {'code': -32000},
  });
  check(await rejected, 'server error returned as success');
  final events = rpc.events.first;
  wire.input.add({
    'id': 'approval',
    'method': 'item/commandExecution/requestApproval',
  });
  check(
    (await events)['id'] == 'approval',
    'server request was consumed as response',
  );
  final pending = fails(rpc.request('pending', const {}));
  await wire.input.close();
  check(await pending, 'EOF left RPC pending');
  check(
    await fails(rpc.request('later', const {})),
    'closed RPC accepted a request',
  );
  rpc.close();
}
