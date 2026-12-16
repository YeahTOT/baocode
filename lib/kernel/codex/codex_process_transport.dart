import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'codex_transport.dart';

/// JSONL over a single official App Server process. Stderr is consumed without
/// surfacing payloads which might contain paths or account information.
final class CodexProcessTransport implements CodexTransport {
  CodexProcessTransport(this._process) {
    _process.stderr.listen((_) {}, onError: (Object _) {});
    _process.stdin.done.then<void>((_) {}, onError: (Object _) {});
    messages = _process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .where((line) => line.trim().isNotEmpty)
        .map(_decode);
  }

  static Future<CodexProcessTransport> start({
    required String executable,
    required String workingDirectory,
  }) async => CodexProcessTransport(
    await Process.start(
      executable,
      const ['app-server', '--listen', 'stdio://'],
      workingDirectory: workingDirectory,
      runInShell: false,
    ),
  );

  final Process _process;
  bool _closed = false;

  Future<int> get exitCode => _process.exitCode;

  @override
  late final Stream<Map<String, Object?>> messages;

  static Map<String, Object?> _decode(String line) {
    try {
      final frame = jsonDecode(line);
      if (frame is Map<String, Object?>) return frame;
    } on FormatException {
      // Preserve the error class without exposing a frame to UI or logs.
    }
    throw const FormatException('Invalid Codex App Server JSON-RPC frame');
  }

  @override
  void write(Map<String, Object?> message) {
    if (_closed) throw StateError('Codex App Server transport is closed');
    _process.stdin.writeln(jsonEncode(message));
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    unawaited(
      _process.stdin.close().then<void>((_) {}, onError: (Object _) {}),
    );
    _process.kill();
  }
}
