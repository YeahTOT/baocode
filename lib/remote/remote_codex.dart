import 'dart:async';
import 'dart:io';

import '../kernel/codex/codex_process_transport.dart';
import '../kernel/codex/codex_windows_executable.dart';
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
    var localExecutable = executable;
    if (Platform.isWindows) {
      if (executable == 'codex') {
        final path =
            Platform.environment.entries
                .where((entry) => entry.key.toUpperCase() == 'PATH')
                .firstOrNull
                ?.value ??
            '';
        localExecutable =
            resolveWindowsCodex(
              path,
              exists: (candidate) => File(candidate).existsSync(),
            ) ??
            (throw StateError('Install the official native codex.exe on PATH'));
      } else if (!isLocalWindowsAbsolutePath(executable) ||
          !executable.toLowerCase().endsWith('.exe')) {
        throw ArgumentError('Use an absolute local .exe path for Codex');
      }
    }
    return CodexProcessTransport.start(
      executable: localExecutable,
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
