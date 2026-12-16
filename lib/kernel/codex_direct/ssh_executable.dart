import 'package:path/path.dart' as p;

import 'local_host.dart' show codexDirectLinuxX64Sha256;
import 'rpc.dart';

typedef CodexSshRead = Future<String> Function(
  String executable,
  List<String> arguments,
);

/// Check the binary on the same host as the project, before spawning it.
/// Commands here use fixed absolute Linux executables and separate arguments.
Future<String> verifiedSshCodexExecutable({
  required String binary,
  required String projectCwd,
  required CodexSshRead run,
}) async {
  bool valid(String path) =>
      p.posix.isAbsolute(path) &&
      !path.contains('\n') &&
      !path.contains('\r') &&
      !path.contains('\x00');

  if (!valid(binary) || !valid(projectCwd)) {
    throw const CodexDirectRpcException('Invalid Codex SSH project path.');
  }
  final real = (await run('/usr/bin/readlink', [
    '-f',
    '--',
    binary,
  ])).trimRight();
  final root = (await run('/usr/bin/readlink', [
    '-f',
    '--',
    projectCwd,
  ])).trimRight();
  if (!valid(real) ||
      !valid(root) ||
      p.posix.equals(root, real) ||
      p.posix.isWithin(root, real)) {
    throw const CodexDirectRpcException(
      'Codex must be installed outside the SSH project.',
    );
  }
  final bytes = int.tryParse(
    (await run('/usr/bin/stat', ['-c', '%s', '--', real])).trim(),
  );
  if (bytes == null || bytes <= 0 || bytes > (512 << 20)) {
    throw const CodexDirectRpcException('Not a supported Codex executable.');
  }
  final answer = await run('/usr/bin/sha256sum', ['--', real]);
  if (!answer.startsWith('$codexDirectLinuxX64Sha256  ')) {
    throw const CodexDirectRpcException(
      'The SSH Codex executable does not match the supported build.',
    );
  }
  return real;
}
