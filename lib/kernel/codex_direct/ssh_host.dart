import 'dart:async';

import '../../remote/remote_location.dart';
import '../../remote/ssh_host.dart';
import 'connection.dart';
import 'local_host.dart' show codexProviderEnvOverrides;
import 'rpc.dart';
import 'ssh_executable.dart';

/// Start Codex over the project's existing BaoCode SSH connection. There is
/// no app-server listener exposed on the network and no local execution
/// fallback. The caller must ask only on behalf of the selected project.
Future<CodexHostConnection> launchSshCodexHost({
  required String location,
  required String binary,
  required void Function(Map<String, Object?>) onEvent,
  required void Function(Map<String, Object?>) onServerRequest,
}) async {
  final host = RemoteLocation.hostOf(location);
  if (host == null || host.isEmpty || RemoteLocation.isWsl(host)) {
    throw const CodexDirectRpcException(
      'Select a Linux SSH project for Codex.',
    );
  }
  final cwd = RemoteLocation.pathOf(location);
  final client = await SshHosts.instance[host].ready;
  if (client.hello?.platform.os != 'linux') {
    throw const CodexDirectRpcException('Unsupported Codex SSH project host.');
  }
  final executable = await verifiedSshCodexExecutable(
    binary: binary,
    projectCwd: cwd,
    run: (command, arguments) async {
      final cancel = Completer<void>();
      final timer = Timer(const Duration(seconds: 30), cancel.complete);
      try {
        final result = await client.run(
          command,
          arguments,
          cwd: '/',
          login: false,
          cancel: cancel.future,
        );
        if (result.exitCode != 0 || result.stdout.length > 4096) {
          throw const CodexDirectRpcException(
            'Could not verify the official Codex executable on this SSH host.',
          );
        }
        return result.stdout;
      } finally {
        timer.cancel();
      }
    },
  );
  final process = await client.start('/usr/bin/env', [
    for (final key in codexProviderEnvOverrides) ...['-u', key],
    '--',
    executable,
    'app-server',
    '--listen',
    'stdio://',
  ], cwd: cwd);
  final stderr = process.stderr.listen((_) {});
  return connectCodexHost(
    stdout: process.stdout,
    send: process.write,
    onEvent: onEvent,
    onServerRequest: onServerRequest,
    terminate: () async {
      try {
        await process.closeStdin().timeout(const Duration(seconds: 2));
        await process.exitCode.timeout(const Duration(seconds: 2));
      } on Object {
        process.kill(force: true);
        await process.exitCode.timeout(const Duration(seconds: 5));
      } finally {
        await stderr.cancel();
      }
    },
  );
}
