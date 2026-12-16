import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'rpc.dart';

final _hexSha256 = RegExp(r'^[a-f0-9]{64}$');
final _localWindowsPath = RegExp(r'^[A-Za-z]:[\\/]');

/// Resolve a candidate from the native installation and verify its digest
/// against the official artifact before launch. Never accept a project-local
/// executable, including one reached through a link outside the project.
Future<String> verifiedCodexExecutable({
  required String candidate,
  required String projectCwd,
  required String sha256Digest,
}) async {
  if (!p.isAbsolute(candidate) ||
      !p.isAbsolute(projectCwd) ||
      !_hexSha256.hasMatch(sha256Digest) ||
      (Platform.isWindows && !_localWindowsPath.hasMatch(candidate))) {
    throw const CodexDirectRpcException('Invalid native Codex path or digest.');
  }
  try {
    final binary = await File(candidate).resolveSymbolicLinks();
    final project = await Directory(projectCwd).resolveSymbolicLinks();
    if (p.equals(project, binary) ||
        p.isWithin(project, binary) ||
        (Platform.isWindows && !_localWindowsPath.hasMatch(binary))) {
      throw const CodexDirectRpcException(
        'Codex must be installed outside the project on this host.',
      );
    }
    final file = File(binary);
    final stat = await file.stat();
    if (stat.type != FileSystemEntityType.file || stat.size > (512 << 20)) {
      throw const CodexDirectRpcException('Not a supported Codex executable.');
    }
    final digest = await Isolate.run(() async {
      final bytes = File(binary).openRead();
      return (await sha256.bind(bytes).first).toString();
    });
    if (digest != sha256Digest) {
      throw const CodexDirectRpcException(
        'The installed Codex executable does not match the supported build.',
      );
    }
    return binary;
  } on FileSystemException {
    throw const CodexDirectRpcException(
      'The official Codex executable is unavailable on this project host.',
    );
  }
}
