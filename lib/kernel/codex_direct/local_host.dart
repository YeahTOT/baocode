import 'dart:async';
import 'dart:io';

import 'connection.dart';
import 'executable.dart';
import 'rpc.dart';

const codexDirectCliVersion = '0.177.3';
const codexDirectLinuxX64Sha256 =
    '09896056e5ecc23fa753f5bc300cdde6bf0226f5d09aa2fe9f3e7271bfc72d5e';
const codexDirectWindowsX64Sha256 =
    '93964f27dbf1e66e88abb933a8dc31e8e8985228ed3a12d001edff8753d082c2';

const codexProviderEnvOverrides = {
  'CODEX_API_KEY',
  'OPENAI_API_KEY',
  'OPENAI_BASE_URL',
  'CHATGPT_BASE_URL',
  'CODEX_HOME_OVERRIDE',
};

/// Start a checksum-verified native CLI on this project host. Do not use
/// project wrappers, a shell, an externally configured WebSocket, or a
/// client-provided OAuth token. The CLI owns its file/credential-store login.
Future<CodexHostConnection> launchLocalCodexHost({
  required String binary,
  required String cwd,
  required void Function(Map<String, Object?>) onEvent,
  required void Function(Map<String, Object?>) onServerRequest,
  Map<String, String>? environment,
}) async {
  final digest = switch ((Platform.isWindows, Platform.isLinux)) {
    (true, _) => codexDirectWindowsX64Sha256,
    (_, true) => codexDirectLinuxX64Sha256,
    _ => throw const CodexDirectRpcException('Unsupported Codex project host.'),
  };
  final executable = await verifiedCodexExecutable(
    candidate: binary,
    projectCwd: cwd,
    sha256Digest: digest,
  );
  final Process process;
  try {
    process = await Process.start(
      executable,
      ['app-server', '--listen', 'stdio://'],
      workingDirectory: cwd,
      runInShell: false,
      includeParentEnvironment: false,
      environment: {
        for (final entry in (environment ?? Platform.environment).entries)
          if (!codexProviderEnvOverrides.contains(entry.key.toUpperCase()))
            entry.key: entry.value,
      },
    );
  } on ProcessException {
    throw const CodexDirectRpcException(
      'Could not start the official Codex executable on this host.',
    );
  }
  // Stderr may contain user environment details; drain it without logging.
  final stderr = process.stderr.listen((_) {});
  // A broken pipe is also reflected by the RPC stream or process exit.
  unawaited(process.stdin.done.then<void>((_) {}, onError: (Object _) {}));
  return connectCodexHost(
    stdout: process.stdout,
    send: process.stdin.add,
    onEvent: onEvent,
    onServerRequest: onServerRequest,
    terminate: () async {
      try {
        await process.stdin.close().timeout(const Duration(seconds: 2));
        await process.exitCode.timeout(const Duration(seconds: 2));
      } on Object {
        process.kill(ProcessSignal.sigkill);
        await process.exitCode.timeout(const Duration(seconds: 5));
      } finally {
        await stderr.cancel();
      }
    },
  );
}
