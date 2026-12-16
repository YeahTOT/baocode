// ignore_for_file: avoid_relative_lib_imports
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../lib/kernel/codex_direct/history.dart';
import '../lib/kernel/codex_direct/owned_threads.dart';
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
  await recoverFirstTurn(emitStarted: false);
  await recoverFirstTurn(emitStarted: true);
}

Future<void> recoverFirstTurn({required bool emitStarted}) async {
  final profile = await Directory.systemTemp.createTemp('codex-send-recovery-');
  final output = StreamController<List<int>>();
  var accepted = 0;
  var acceptedText = '';
  var opened = 0;
  var resumed = 0;
  var observedStart = false;
  var rejectStorage = true;
  var stored = false;
  final pendingRecord = CodexOwnedThread(
    id: 'first-owned',
    project: '/project',
    accountTag: List.filled(64, 'a').join(),
    model: (id: 'gpt', slug: 'official-gpt', label: 'GPT'),
    updatedAt: DateTime.utc(2026, 12, 16),
  );
  void respond(Map<String, Object?> frame) {
    output.add(utf8.encode('${jsonEncode(frame)}\n'));
  }

  final rpc = CodexDirectRpc(
    stdout: output.stream,
    requestTimeout: const Duration(milliseconds: 150),
    send: (data) {
      final request = jsonDecode(utf8.decode(data)) as Map;
      final params = request['params'] as Map;
      final method = request['method'];
      if (method == 'turn/start') {
        accepted++;
        check(stored, 'the first thread is indexed before input is sent');
        acceptedText = (params['input'] as List).single['text'] as String;
        if (emitStarted) {
          respond({
            'method': 'turn/started',
            'params': {
              'threadId': 'first-owned',
              'turn': {'id': 'accepted'},
            },
          });
        }
        // The accepted prompt is stored, but the RPC reply never arrives.
        return;
      }
      if (method == 'thread/start') opened++;
      if (method == 'thread/resume') resumed++;
      if (method == 'thread/resume' || method == 'thread/items/list') {
        check(params['threadId'] == pendingRecord.id, 'owned thread only');
      }
      final result = switch (method) {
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
          'account': {'type': 'chatgpt'},
        },
        'thread/start' || 'thread/resume' => {
          'cwd': '/project',
          'modelProvider': 'openai',
          'model': 'official-gpt',
          'thread': {
            'id': 'first-owned',
            'cwd': '/project',
            'modelProvider': 'openai',
          },
        },
        'thread/items/list' => {
          'data': [
            {
              'turnId': 'accepted',
              'item': {
                'id': 'user-one',
                'type': 'userMessage',
                'content': [
                  {'type': 'text', 'text': acceptedText},
                ],
              },
            },
          ],
        },
        _ => throw StateError('Unexpected method: $method'),
      };
      respond({'id': request['id'], 'result': result});
    },
    onEvent: (event) => observedStart = event['method'] == 'turn/started',
    onServerRequest: (_) {},
  );
  try {
    final session = await CodexDirectSession.open(
      rpc: rpc,
      cwd: pendingRecord.project,
      model: pendingRecord.model.slug,
    );
    final store = CodexOwnedThreads(profile);
    Future<void> recordOwnership() async {
      if (rejectStorage) throw const FileSystemException('index unavailable');
      await store.keep(pendingRecord);
      stored = true;
    }

    await refuse(
      () => session.sendText('not sent', beforeTurnStart: recordOwnership),
      definitelyUnsent: true,
    );
    check(accepted == 0 && (await store.list()).isEmpty, 'no unindexed send');
    rejectStorage = false;
    await refuse(
      () => session.sendText('accepted once', beforeTurnStart: recordOwnership),
      definitelyUnsent: false,
    );
    check(observedStart == emitStarted, 'exercise both event orderings');
    final reopenedStore = CodexOwnedThreads(profile);
    final owned = await reopenedStore.locate(
      pendingRecord.id,
      pendingRecord.project,
    );
    check(
      owned?.accountTag == pendingRecord.accountTag,
      'durable scoped index',
    );
    final restored = await CodexDirectSession.open(
      rpc: rpc,
      cwd: owned!.project,
      model: owned.model.slug,
      resumeId: owned.id,
    );
    final history = await readCodexTextHistory(rpc, restored.threadId);
    check(history.messages.single.text == 'accepted once', 'native history');
    check(opened == 1 && resumed == 1 && accepted == 1, 'no replay or import');
  } finally {
    rpc.close();
    await output.close();
    await profile.delete(recursive: true);
  }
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
