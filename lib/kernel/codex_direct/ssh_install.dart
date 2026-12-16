import 'dart:async';

import 'package:path/path.dart' as p;

import '../../remote/remote_location.dart';
import '../../remote/ssh_host.dart';
import 'local_host.dart' show codexDirectLinuxX64Sha256;
import 'rpc.dart';
import 'ssh_install_plan.dart';

String managedCodexSshPath(String home) =>
    p.posix.join(home, '.baocode-server', 'codex-direct', '0.177.3', 'codex');

final class CodexSshSetupNeeded implements Exception {
  const CodexSshSetupNeeded();
  @override
  String toString() =>
      'This Linux SSH host needs the verified official Codex companion.';
}

Future<void> installCodexOnSshProject(
  String location, {
  Future<void>? cancel,
}) async {
  final name = RemoteLocation.hostOf(location);
  if (name == null || name.isEmpty || RemoteLocation.isWsl(name)) {
    throw const CodexDirectRpcException('Select a Linux SSH project.');
  }
  final host = SshHosts.instance[name];
  final client = await host.ready;
  final platform = client.hello?.platform;
  final home = host.home;
  if (platform == null ||
      platform.os != 'linux' ||
      platform.arch != 'x64' ||
      home == null ||
      !p.posix.isAbsolute(home)) {
    throw const CodexDirectRpcException(
      'Official Codex install currently needs Linux x64.',
    );
  }
  final deadline = Completer<void>();
  final timeout = Timer(const Duration(minutes: 4), deadline.complete);
  try {
    final result = await client.run(
      '/bin/sh',
      [
        '-c',
        codexSshInstallScript,
        'baocode-codex-install',
        home,
        codexLinuxArchive,
        codexLinuxArchiveSha256,
        codexDirectLinuxX64Sha256,
      ],
      cwd: '/',
      login: false,
      cancel: cancel == null
          ? deadline.future
          : Future.any([cancel, deadline.future]),
    );
    if (result.exitCode != 0) {
      throw const CodexDirectRpcException(
        'Codex was not installed. The host needs curl, tar, and GitHub access. Existing binaries were not replaced.',
      );
    }
  } finally {
    timeout.cancel();
  }
}
