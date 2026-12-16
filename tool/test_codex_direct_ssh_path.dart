// Runs on standalone Dart with the repository's package configuration.
// ignore_for_file: avoid_relative_lib_imports

import '../lib/kernel/codex_direct/rpc.dart';
import '../lib/kernel/codex_direct/ssh_executable.dart';

Future<void> main() async {
  final commands = <String>[];
  Future<String> run(String executable, List<String> argv) async {
    commands.add(executable);
    switch (executable) {
      case '/usr/bin/readlink':
        return switch (argv.last) {
          '/usr/local/bin/codex' => '/trusted directory/codex\n',
          '/usr/local/bin/linked' => '/home/alice/project/codex\n',
          final other => '$other\n',
        };
      case '/usr/bin/stat':
        return '300445368\n';
      case '/usr/bin/sha256sum':
        return '09896056e5ecc23fa753f5bc300cdde6bf0226f5d09aa2fe9f3e7271bfc72d5e  ${argv.last}\n';
      default:
        throw StateError('Unexpected command.');
    }
  }

  final verified = await verifiedSshCodexExecutable(
    binary: '/usr/local/bin/codex',
    projectCwd: '/home/alice/project',
    run: run,
  );
  if (verified != '/trusted directory/codex') throw StateError('Wrong path.');
  commands.clear();
  try {
    await verifiedSshCodexExecutable(
      binary: '/usr/local/bin/linked',
      projectCwd: '/home/alice/project',
      run: run,
    );
    throw StateError('Accepted project binary.');
  } on CodexDirectRpcException {
    if (commands.contains('/usr/bin/sha256sum')) {
      throw StateError('Project candidate should have been rejected early.');
    }
  }
}
