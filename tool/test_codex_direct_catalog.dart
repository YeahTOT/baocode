// Runs on a standalone Dart SDK without Flutter package resolution.
// ignore_for_file: avoid_relative_lib_imports

import 'dart:async';
import 'dart:convert';

import '../lib/kernel/codex_direct/catalog.dart';
import '../lib/kernel/codex_direct/rpc.dart';

Future<void> main() async {
  final stdout = StreamController<List<int>>();
  final methods = <String>[];
  String accountType = 'signedOut';
  var cursorCycle = false;
  final rpc = CodexDirectRpc(
    stdout: stdout.stream,
    send: (bytes) {
      final req = jsonDecode(utf8.decode(bytes)) as Map;
      final method = req['method'] as String;
      methods.add(method);
      final result = switch (method) {
        'account/read' => {
          'account': accountType == 'signedOut' ? null : {'type': accountType},
        },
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
        'model/list' => {
          'data': [
            {
              'id': (req['params'] as Map)['cursor'] == null
                  ? 'catalog-gpt'
                  : 'later-gpt',
              'model': 'official-gpt',
              'displayName': 'Official GPT',
              'hidden': false,
              'inputModalities': ['text', 'image'],
              'defaultReasoningEffort': 'medium',
              'supportedReasoningEfforts': [
                {'reasoningEffort': 'low'},
                {'reasoningEffort': 'medium'},
                {'reasoningEffort': 'high'},
              ],
            },
            {
              'id': 'hidden-gpt',
              'model': 'hidden-gpt',
              'displayName': 'Hidden GPT',
              'hidden': true,
            },
          ],
          'nextCursor': cursorCycle ? 'same' : null,
        },
        _ => throw StateError('Unexpected method'),
      };
      stdout.add(
        utf8.encode('${jsonEncode({'id': req['id'], 'result': result})}\n'),
      );
    },
    onEvent: (_) {},
    onServerRequest: (_) {},
  );

  check(
    (await loadCodexCatalog(rpc, '/project')).account ==
        CodexHostAccount.signedOut,
    'signed-out host can show a setup entry',
  );
  check(!methods.contains('model/list'), 'no signed-out catalog');
  accountType = 'apiKey';
  check(
    (await loadCodexCatalog(rpc, '/project')).account ==
        CodexHostAccount.unsupported,
    'API-key account is not an official ChatGPT session',
  );
  check(!methods.contains('model/list'), 'unsupported account does not list');
  accountType = 'chatgpt';
  final catalog = await loadCodexCatalog(rpc, '/project');
  check(
    catalog.models.single.slug == 'official-gpt',
    'use official wire slug and hide hidden models',
  );
  final effort = catalog.tuning['catalog-gpt']!;
  check(
    effort.options.join(',') == 'low,medium,high' &&
        effort.defaultValue == 'medium' &&
        effort.images,
    'model efforts come from the official native model catalog',
  );
  cursorCycle = true;
  try {
    await loadCodexCatalog(rpc, '/project');
    throw StateError('Repeated cursor accepted.');
  } on CodexDirectRpcException catch (error) {
    check(error.message.contains('cursor'), 'repeated cursor rejected');
  }
  check(!methods.contains('turn/start'), 'discovery sends no prompt');
  rpc.close();
  await stdout.close();
}

void check(bool ok, String message) {
  if (!ok) throw StateError(message);
}
