import 'dart:async';

import '../kernel/codex/codex_process_transport.dart';
import 'remote_location.dart';
import 'ssh_host.dart';

/// Starts the official CLI on the project's own host and as that host's
/// authenticated user. No fallback to another machine, token transfer,
/// exposed listener, or shell interpolation.
Future<CodexProcessTransport> startProjectCodex(
  String location, {
  String executable = 'codex',
}) async {
  final host = RemoteLocation.hostOf(location);
  final path = RemoteLocation.pathOf(location);
  if (host == null) {
    return CodexProcessTransport.start(
      executable: executable,
      workingDirectory: path,
    );
  }
  final client = await SshHosts.instance[host].ready;
  final process = await client.start(
    executable,
    CodexProcessTransport.arguments,
    cwd: path,
  );
  return CodexProcessTransport.streams(
    stdout: process.stdout,
    stderr: process.stderr,
    exitCode: process.exitCode,
    sendBytes: process.write,
    terminate: () {
      unawaited(process.closeStdin().catchError((Object _) {}));
      process.kill();
    },
  );
}
