import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'codex_transport.dart';

/// JSONL over a single official App Server process. Stderr is consumed without
/// surfacing payloads which might contain paths or account information.
final class CodexProcessTransport implements CodexTransport {
  factory CodexProcessTransport(Process process) {
    process.stdin.done.then<void>((_) {}, onError: (Object _) {});
    return CodexProcessTransport.streams(
      stdout: process.stdout,
      stderr: process.stderr,
      exitCode: process.exitCode,
      sendBytes: process.stdin.add,
      terminate: () {
        unawaited(
          process.stdin.close().then<void>((_) {}, onError: (Object _) {}),
        );
        process.kill();
      },
    );
  }

  /// Byte streams from the chosen host. The remote process closes stdout
  /// when it exits or when its remote session can no longer be recovered.
  CodexProcessTransport.streams({
    required Stream<List<int>> stdout,
    required Stream<List<int>> stderr,
    required this.exitCode,
    required void Function(List<int>) sendBytes,
    required void Function() terminate,
  }) : _sendBytes = sendBytes,
       _terminate = terminate {
    stderr.listen((_) {}, onError: (Object _) {});
    messages = stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .where((line) => line.trim().isNotEmpty)
        .map(_decode);
  }

  static const arguments = ['app-server', '--listen', 'stdio://'];

  static Future<CodexProcessTransport> start({
    required String executable,
    required String workingDirectory,
  }) async => CodexProcessTransport(
    await Process.start(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      runInShell: false,
    ),
  );

  final void Function(List<int>) _sendBytes;
  final void Function() _terminate;
  final Future<int> exitCode;
  bool _closed = false;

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
    _sendBytes(utf8.encode('${jsonEncode(message)}\n'));
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _terminate();
  }
}
