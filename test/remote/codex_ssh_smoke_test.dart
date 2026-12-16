// Uses a pinned loopback SSH fixture provisioned by tool/codex_ssh_smoke.sh.
import 'dart:io';

import 'package:bao_remote/client.dart' show SshAuth, SshServer;
import 'package:baocode/kernel/codex/codex_discovery.dart';
import 'package:baocode/kernel/codex/codex_rpc.dart';
import 'package:baocode/kernel/codex/codex_session.dart';
import 'package:baocode/models/secret_store.dart';
import 'package:baocode/remote/remote_codex.dart';
import 'package:baocode/remote/remote_location.dart';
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
    'official signed-out Codex stdio on the authenticated Linux SSH host',
    () async {
      final root = fixture!;
      final sshPort = port!;
      final isolated = File(p.join(root, 'isolated.conf'));
      await isolated.writeAsString(
        'Host *\n'
        '  UserKnownHostsFile "${p.join(root, 'known_hosts')}"\n'
        '  GlobalKnownHostsFile /dev/null\n'
        '  StrictHostKeyChecking yes\n',
      );
      final previous = SshHosts.instance;
      final hosts = SshHosts.instance = SshHosts(
        passwords: SshPasswords(secrets: MemorySecretStore()),
        configFile: p.join(root, 'ssh_config'),
        configIncludes: [isolated.path],
        controlDir: p.join(root, 'control'),
      );
      addTearDown(() async {
        SshHosts.instance = previous;
        await hosts.closeAll();
      });
      hosts.savedServers = () => {
        'codex-fixture': SshServer(
          hostName: '127.0.0.1',
          port: sshPort,
          user: 'tester',
          auth: SshAuth.key,
          identityFile: p.join(root, 'client_key'),
        ),
      };
      const cwd = '/home/tester/project smoke';
      final project = RemoteLocation.of('codex-fixture', cwd);
      final remote = await hosts['codex-fixture'].reconnect();
      expect(remote.hello?.protocol, 14);
      expect(remote.hello?.home, '/home/tester');

      final transport = await startProjectCodex(project);
      final rpc = CodexRpc(transport);
      final session = CodexSession(rpc, cwd: cwd);
      addTearDown(session.close);
      await session.initialize();
      final discovery = CodexDiscovery(rpc);
      final account = await discovery.account();
      expect(account.kind, CodexAccountKind.signedOut);
      expect(await discovery.usesOfficialChatGptRoute(cwd), isTrue);
      expect(session.threadId, isNull);
    },
    skip: fixture == null || port == null,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
