// Runs on a standalone Dart SDK without Flutter package resolution.
// ignore_for_file: avoid_relative_lib_imports

import 'dart:async';
import 'dart:convert';

import '../lib/kernel/codex_direct/device_login.dart';
import '../lib/kernel/codex_direct/rpc.dart';

Future<void> main() async {
  final stdout = StreamController<List<int>>();
  final methods = <String>[];
  var account = false;
  var url = 'https://auth.openai.com/codex/device';
  late CodexDeviceLogin login;
  void output(Object value) =>
      stdout.add(utf8.encode('${jsonEncode(value)}\n'));
  final rpc = CodexDirectRpc(
    stdout: stdout.stream,
    send: (bytes) {
      final msg = jsonDecode(utf8.decode(bytes)) as Map;
      final method = msg['method'] as String;
      methods.add(method);
      if (method == 'account/login/start' &&
          url.startsWith('https://auth.openai.com/')) {
        account = true;
        output({
          'method': 'account/login/completed',
          'params': {'loginId': 'request-1', 'success': true},
        });
      }
      final response = switch (method) {
        'config/read' => {
          'config': {
            'chatgpt_base_url': 'https://chatgpt.com/backend-api/',
            'openai_base_url': null,
          },
        },
        'modelProvider/list' => {
          'defaultProviderId': 'openai',
          'data': [
            {
              'id': 'openai',
              'baseUrl': null,
              'canEdit': false,
              'settings': {'type': 'openai'},
            },
          ],
        },
        'account/read' => {
          'account': account ? {'type': 'chatgpt'} : null,
        },
        'account/login/start' => {
          'type': 'chatgptDeviceCode',
          'loginId': 'request-1',
          'userCode': 'ABCD-EFGH',
          'verificationUrl': url,
        },
        'account/login/cancel' => {'status': 'canceled'},
        _ => throw StateError('Unexpected request.'),
      };
      output({'id': msg['id'], 'result': response});
    },
    onEvent: (event) => login.observe(event),
    onServerRequest: (_) {},
  );
  login = CodexDeviceLogin(rpc, '/project');
  if (methods.isNotEmpty) {
    throw StateError('Sign-in started before user action.');
  }
  final challenge = await login.start();
  if (challenge.code != 'ABCD-EFGH' ||
      await challenge.outcome != DeviceLoginOutcome.signedIn) {
    throw StateError('Matching early completion was missed.');
  }
  account = false;
  url = 'https://auth.openai.com.attacker.invalid/codex/device';
  try {
    await login.start();
    throw StateError('Unofficial URL was accepted.');
  } on CodexDirectRpcException {
    if (methods.last != 'account/login/cancel') {
      throw StateError('Invalid challenge was not canceled.');
    }
  }
  rpc.close();
  await stdout.close();
}
