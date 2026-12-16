import 'dart:async';

import 'codex_transport.dart';

/// Multiplexes App Server responses, unsolicited events and server requests.
/// Server-request IDs use a different direction and must never resolve a
/// client request, even when their numeric values coincide.
final class CodexRpc {
  CodexRpc(this._wire) {
    _subscription = _wire.messages.listen(
      _read,
      onError: (Object _) => close(),
      onDone: close,
    );
  }

  final CodexTransport _wire;
  late final StreamSubscription<Map<String, Object?>> _subscription;
  final _events = StreamController<Map<String, Object?>>.broadcast(sync: true);
  final _pending = <int, Completer<Map<String, Object?>>>{};
  int _next = 0;
  bool _closed = false;

  Stream<Map<String, Object?>> get events => _events.stream;

  Future<Map<String, Object?>> request(
    String method,
    Map<String, Object?> params, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    if (_closed) throw StateError('Codex App Server disconnected');
    final id = ++_next;
    final pending = Completer<Map<String, Object?>>();
    _pending[id] = pending;
    try {
      _wire.write({'id': id, 'method': method, 'params': params});
      return await pending.future.timeout(timeout);
    } finally {
      _pending.remove(id);
    }
  }

  void notify(String method, [Map<String, Object?>? params]) {
    if (_closed) throw StateError('Codex App Server disconnected');
    _wire.write({'method': method, 'params': ?params});
  }

  void answer(Object id, Map<String, Object?> result) {
    if (_closed) throw StateError('Codex App Server disconnected');
    _wire.write({'id': id, 'result': result});
  }

  void _read(Map<String, Object?> frame) {
    if (_closed) return;
    if (frame.containsKey('method')) {
      _events.add(frame);
      return;
    }
    final pending = _pending.remove(frame['id']);
    if (pending == null) return;
    if (frame.containsKey('error')) {
      final error = frame['error'];
      final code = error is Map ? error['code'] : null;
      pending.completeError(
        StateError(
          'Codex App Server rejected the request (${code is num ? code : 'unknown error'})',
        ),
      );
    } else {
      final value = frame['result'];
      if (value == null || value is Map<String, Object?>) {
        pending.complete(value as Map<String, Object?>? ?? const {});
      } else {
        pending.completeError(
          const FormatException('Unexpected Codex RPC result'),
        );
      }
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    for (final pending in _pending.values) {
      pending.completeError(StateError('Codex App Server disconnected'));
    }
    _pending.clear();
    unawaited(_subscription.cancel());
    unawaited(_events.close());
    _wire.close();
  }
}
