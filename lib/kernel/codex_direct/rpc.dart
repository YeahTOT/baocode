import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

/// JSONL message framing for the official App Server's stdio transport.
/// Deliberately does not know about account credentials, hosts, or HTTP.
final class CodexDirectRpc {
  CodexDirectRpc({
    required Stream<List<int>> stdout,
    required this._send,
    required this._onEvent,
    required this._onServerRequest,
    this.maxLineBytes = 16 << 20,
    this.requestTimeout = const Duration(seconds: 30),
  }) {
    if (maxLineBytes <= 0 || requestTimeout <= Duration.zero) {
      throw ArgumentError('Invalid App Server RPC bounds.');
    }
    _input = stdout.listen(
      _receive,
      onError: (Object _, StackTrace _) => _close('App Server I/O failed.'),
      onDone: () => _close('App Server disconnected.'),
    );
    if (_closed.isCompleted) unawaited(_input?.cancel());
  }

  final int maxLineBytes;
  final Duration requestTimeout;
  final void Function(List<int>) _send;
  final void Function(Map<String, Object?>) _onEvent;
  final void Function(Map<String, Object?>) _onServerRequest;
  final _line = BytesBuilder(copy: true);
  final _closed = Completer<void>();
  final _pending = <int, _Pending>{};
  StreamSubscription<List<int>>? _input;
  int _nextId = 0;
  static const _maxInFlight = 64;

  Future<void> get closed => _closed.future;
  bool get isClosed => _closed.isCompleted;

  /// Assigns an ID before sending. No timeout or disconnect is retried here:
  /// the App Server might already have accepted the original turn.
  Future<Map<String, Object?>> request(
    String method,
    Map<String, Object?> params,
  ) async {
    _ensureOpen();
    if (_pending.length >= _maxInFlight) {
      throw const CodexDirectRpcException('Too many App Server requests.');
    }
    final id = ++_nextId;
    final data = _encode({'id': id, 'method': method, 'params': params});
    final reply = Completer<Map<String, Object?>>();
    final timer = Timer(requestTimeout, () {
      _pending
          .remove(id)
          ?.reply
          .completeError(
            const CodexDirectRpcException('App Server request timed out.'),
          );
    });
    _pending[id] = (reply: reply, timer: timer);
    _write(data);
    return reply.future;
  }

  void notify(String method, [Map<String, Object?>? params]) {
    _ensureOpen();
    _write(_encode({'method': method, 'params': ?params}));
  }

  void reply(Object id, Map<String, Object?> result) {
    _ensureOpen();
    if (id is! String && id is! int) {
      throw ArgumentError('Invalid App Server request ID.');
    }
    _write(_encode({'id': id, 'result': result}));
  }

  void replyUnsupported(Object id) {
    _ensureOpen();
    if (id is! String && id is! int) {
      throw ArgumentError('Invalid App Server request ID.');
    }
    _write(
      _encode({
        'id': id,
        'error': {
          'code': -32601,
          'message': 'This BaoCode client does not support the request.',
        },
      }),
    );
  }

  void close() => _close('App Server connection closed.');

  void _ensureOpen() {
    if (_closed.isCompleted) {
      throw const CodexDirectRpcException('App Server connection closed.');
    }
  }

  List<int> _encode(Map<String, Object?> message) {
    final bytes = utf8.encode(jsonEncode(message));
    if (bytes.length > maxLineBytes) {
      throw const CodexDirectRpcException('App Server request is too large.');
    }
    return [...bytes, 10];
  }

  void _write(List<int> data) {
    try {
      _send(data);
    } on Object {
      _close('App Server write failed.');
    }
  }

  void _close(String reason) {
    if (_closed.isCompleted) return;
    _closed.complete();
    unawaited(_input?.cancel());
    _line.clear();
    for (final request in _pending.values) {
      request.timer.cancel();
      request.reply.completeError(CodexDirectRpcException(reason));
    }
    _pending.clear();
  }

  void _receive(List<int> chunk) {
    if (_closed.isCompleted) return;
    var start = 0;
    for (var i = 0; i <= chunk.length; i++) {
      final newline = i < chunk.length && chunk[i] == 10;
      if (_line.length + i - start > maxLineBytes) {
        _close('App Server response exceeds the line limit.');
        return;
      }
      if (!newline && i < chunk.length) continue;
      if (i > start) _line.add(chunk.sublist(start, i));
      if (newline) {
        final line = _line.takeBytes();
        if (line.isNotEmpty) {
          try {
            final message = jsonDecode(utf8.decode(line));
            if (message is! Map<String, Object?>) throw const FormatException();
            _dispatch(message);
          } on Object {
            // Avoid forwarding raw server data, which may contain secrets.
            _close('Invalid App Server message.');
            return;
          }
        }
        if (_closed.isCompleted) return;
        start = i + 1;
      }
    }
  }

  void _dispatch(Map<String, Object?> message) {
    final id = message['id'];
    if (message['method'] is String) {
      if (!message.containsKey('id')) {
        _onEvent(message);
      } else if (id is String || id is int) {
        _onServerRequest(message);
      } else {
        throw const FormatException();
      }
      return;
    }
    if (id is! int) throw const FormatException();
    final pending = _pending.remove(id);
    if (pending == null) {
      return; // A timed-out reply cannot complete another call.
    }
    pending.timer.cancel();
    if (message['error'] case {'code': final int code}) {
      pending.reply.completeError(
        CodexDirectRpcException('App Server rejected the request ($code).'),
      );
    } else if (message['result'] case final Map<String, Object?> result
        when !message.containsKey('error')) {
      pending.reply.complete(result);
    } else {
      pending.reply.completeError(
        const CodexDirectRpcException('Invalid App Server response.'),
      );
      throw const FormatException();
    }
  }
}

typedef _Pending = ({Completer<Map<String, Object?>> reply, Timer timer});

base class CodexDirectRpcException implements Exception {
  const CodexDirectRpcException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Input rejected entirely before a turn was submitted to the native server.
final class CodexInputNotSent extends CodexDirectRpcException {
  const CodexInputNotSent(super.message);
}
