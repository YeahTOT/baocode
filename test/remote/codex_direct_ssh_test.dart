import 'dart:io';

import 'package:bao_remote/client.dart' show SshAuth, SshServer;
import 'package:baocode/kernel/codex_direct/catalog.dart';
import 'package:baocode/kernel/codex_direct/project_runtime.dart';
import 'package:baocode/kernel/codex_direct/ssh_install.dart';
import 'package:baocode/models/secret_store.dart';
import 'package:baocode/remote/ssh_host.dart';
import 'package:baocode/remote/ssh_passwords.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  final fixture = Platform.environment['BAOCODE_CODEX_SSH_FIXTURE'];
  final port = int.tryParse(
    Platform.environment['BAOCODE_CODEX_SSH_PORT'] ?? '',
  );
  test(
    'the selected real SSH project reaches the official signed-out App Server',
    () async {
      final root = fixture!;
      final knownHosts = p.join(root, 'known_hosts');
      final config = File(p.join(root, 'isolated.conf'))
        ..writeAsStringSync(
          'Host *\n'
          '  StrictHostKeyChecking yes\n'
          '  UserKnownHostsFile "$knownHosts"\n'
          '  GlobalKnownHostsFile /dev/null\n',
        );
      final saved = SshHosts.instance;
      final hosts =
          SshHosts(
              passwords: SshPasswords(secrets: MemorySecretStore()),
              configFile: p.join(root, 'baocode-test-ssh'),
              configIncludes: [config.path],
            )
            ..savedServers = () => {
              'codex-fixture': SshServer(
                hostName: '127.0.0.1',
                port: port!,
                user: 'tester',
                auth: SshAuth.key,
                identityFile: p.join(root, 'key'),
              ),
            };
      SshHosts.instance = hosts;
      addTearDown(() async {
        SshHosts.instance = saved;
        await hosts.closeAll();
      });
      Future<CodexProjectRuntime> open() => CodexProjectRuntime.open(
        'ssh://codex-fixture/home/tester/codex project',
        onEvent: (_) {},
        onServerRequest: (_) => fail('Unexpected signed-out server request.'),
      );
      await expectLater(open(), throwsA(isA<CodexSshSetupNeeded>()));
      await installCodexOnSshProject(
        'ssh://codex-fixture/home/tester/codex project',
      );
      final runtime = await open();
      addTearDown(runtime.close);
      expect(runtime.cwd, '/home/tester/codex project');
      final catalog = await runtime.loadModels();
      expect(catalog.account, CodexHostAccount.signedOut);
      expect(catalog.models, isEmpty);
    },
    skip: fixture == null || port == null,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
