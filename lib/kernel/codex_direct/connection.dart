import 'dart:async';

import 'rpc.dart';

/// One project host's native App Server process. Its launcher owns the
/// underlying process and provides an idempotent bounded termination.
final class CodexHostConnection {
  CodexHostConnection._(this.rpc, this._terminate);
  final CodexDirectRpc rpc;
  final Future<void> Function() _terminate;
  Future<void>? _closing;

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    rpc.close();
    await _terminate();
  }
}

/// Complete the official App Server handshake before exposing the RPC peer.
/// This never opens a browser, reads credentials, or starts a turn.
Future<CodexHostConnection> connectCodexHost({
  required Stream<List<int>> stdout,
  required void Function(List<int>) send,
  required Future<void> Function() terminate,
  required void Function(Map<String, Object?>) onEvent,
  required void Function(Map<String, Object?>) onServerRequest,
}) async {
  final rpc = CodexDirectRpc(
    stdout: stdout,
    send: send,
    onEvent: onEvent,
    onServerRequest: onServerRequest,
  );
  final connection = CodexHostConnection._(rpc, terminate);
  unawaited(rpc.closed.then((_) => _attemptClose(connection)));
  try {
    final result = await rpc.request('initialize', {
      'clientInfo': {
        'name': 'baocode',
        'title': 'BaoCode',
        'version': '2.0.14',
      },
      'capabilities': {'experimentalApi': true},
    });
    if (result['userAgent'] is! String) {
      throw const CodexDirectRpcException('Invalid App Server handshake.');
    }
    rpc.notify('initialized');
    if (rpc.isClosed) {
      throw const CodexDirectRpcException('App Server closed during setup.');
    }
    return connection;
  } on Object {
    await _attemptClose(connection);
    rethrow;
  }
}

Future<void> _attemptClose(CodexHostConnection connection) async {
  try {
    await connection.close();
  } on Object {
    // Do not replace the original transport error with a cleanup error.
  }
}
