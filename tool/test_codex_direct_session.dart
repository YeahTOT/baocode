// ignore_for_file: avoid_relative_lib_imports
import 'dart:async';
import 'dart:convert';

import '../lib/kernel/codex_direct/rpc.dart';
import '../lib/kernel/codex_direct/session.dart';

Future<void> main() async {
  final output = StreamController<List<int>>();
  final messages = <Map<String, Object?>>[];
  var reverseProxy = false;
  var account = 'chatgpt';
  var provider = 'openai';
  var failTurn = false;
  final rpc = CodexDirectRpc(
    stdout: output.stream,
    send: (data) {
      final message = (jsonDecode(utf8.decode(data)) as Map)
          .cast<String, Object?>();
      messages.add(message);
      if (failTurn && message['method'] == 'turn/start') {
        output.add(
          utf8.encode(
            '${jsonEncode({
              'id': message['id'],
              'error': {'code': -32000},
            })}\n',
          ),
        );
        return;
      }
      final result = switch (message['method']) {
        'config/read' => {
          'config': {
            'chatgpt_base_url': reverseProxy
                ? 'https://relay.example.invalid/'
                : 'https://chatgpt.com/backend-api/',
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
          'account': {'type': account},
        },
        'thread/start' || 'thread/resume' => {
          'cwd': '/project',
          'modelProvider': provider,
          'model': 'official-gpt',
          'thread': {
            'id': 'bound',
            'cwd': '/project',
            'modelProvider': provider,
          },
        },
        'turn/start' => {
          'turn': {'id': 'first'},
        },
        'turn/interrupt' => <String, Object?>{},
        _ => throw StateError('Unexpected method.'),
      };
      output.add(
        utf8.encode('${jsonEncode({'id': message['id'], 'result': result})}\n'),
      );
    },
    onEvent: (_) {},
    onServerRequest: (_) {},
  );
  final session = await CodexDirectSession.open(
    rpc: rpc,
    cwd: '/project',
    model: 'official-gpt',
  );
  check(session.threadId == 'bound', 'opens a bound native thread');
  check(
    (messages.firstWhere((m) => m['method'] == 'thread/start')['params']
            as Map)['modelProvider'] ==
        'openai',
    'thread creation explicitly selects OpenAI',
  );
  reverseProxy = true;
  await refuse(() => session.sendText('private input'), definitelyUnsent: true);
  check(
    messages.every((v) => v['method'] != 'turn/start'),
    'route redirect prevents send',
  );
  reverseProxy = false;
  account = 'apiKey';
  await refuse(() => session.sendText('private input'), definitelyUnsent: true);
  check(
    messages.every((v) => v['method'] != 'turn/start'),
    'API key prevents send',
  );
  account = 'chatgpt';
  check(
    await session.sendText(
          'allowed',
          effort: 'high',
          images: [
            (
              bytes: base64Decode(
                'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==',
              ),
              mediaType: 'image/png',
            ),
          ],
        ) ==
        'first',
    'authorized native request',
  );
  check(
    (messages.last['params'] as Map)['effort'] == 'high',
    'the selected official effort is sent over App Server',
  );
  final sentInput = (messages.last['params'] as Map)['input'] as List;
  check(
    sentInput.last['type'] == 'image' &&
        (sentInput.last['url'] as String).startsWith('data:image/png;base64,'),
    'the attachment is sent inline only through the project App Server',
  );
  await session.interrupt('first');
  check(
    (messages.last['params'] as Map)['threadId'] == 'bound',
    'interrupt is for the same thread',
  );
  provider = 'relay';
  await refuse(
    () => CodexDirectSession.open(
      rpc: rpc,
      cwd: '/project',
      model: 'official-gpt',
      resumeId: 'bound',
    ),
  );
  final resume =
      messages.firstWhere((m) => m['method'] == 'thread/resume')['params']
          as Map;
  check(
    resume['excludeTurns'] == true,
    'resuming does not eagerly retrieve stale history',
  );
  check(
    messages.where((m) => m['method'] == 'turn/start').length == 1,
    'no fallback or replay',
  );
  session.finish('first');
  failTurn = true;
  await refuse(() => session.sendText('uncertain'), definitelyUnsent: false);
  failTurn = false;
  await refuse(() => session.sendText('never replay'));
  check(
    messages.where((m) => m['method'] == 'turn/start').length == 2,
    'unknown outcome freezes sends',
  );
  rpc.close();
  await output.close();
}

Future<void> refuse(
  Future<Object?> Function() body, {
  bool? definitelyUnsent,
}) async {
  try {
    await body();
  } on CodexDirectRpcException catch (error) {
    if (definitelyUnsent != null &&
        (error is CodexInputNotSent) != definitelyUnsent) {
      throw StateError(
        'Preflight failures and uncertain sends were not separated.',
      );
    }
    return;
  }
  throw StateError('Expected route or session rejection.');
}

void check(bool ok, String reason) {
  if (!ok) throw StateError(reason);
}
