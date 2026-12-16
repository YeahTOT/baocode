import 'dart:async';

import '../lib/kernel/codex/codex_rpc.dart';
import '../lib/kernel/codex/codex_session.dart';
import 'test_codex_rpc.dart' show FakeWire, check, fails;

Future<Map<String, Object?>> at(FakeWire wire, int index, String method) async {
  await Future<void>.delayed(Duration.zero);
  check(wire.writes.length > index, 'Missing $method');
  final frame = wire.writes[index];
  check(frame['method'] == method, 'Expected $method, got ${frame['method']}');
  return frame;
}

void reply(
  FakeWire wire,
  Map<String, Object?> request,
  Map<String, Object?> result,
) => wire.input.add({'id': request['id'], 'result': result});

Future<void> main() async {
  final wire = FakeWire();
  final session = CodexSession(
    CodexRpc(wire),
    cwd: '/project',
    resumeId: 'old',
  );
  final opening = session.openThread('chosen');
  final initialize = await at(wire, 0, 'initialize');
  check(wire.writes.length == 1, 'Opened a thread before initialize response');
  reply(wire, initialize, const {});
  final initialized = await at(wire, 1, 'initialized');
  check(!initialized.containsKey('id'), 'initialized must be a notification');
  final resume = await at(wire, 2, 'thread/resume');
  final params = resume['params'] as Map;
  check(
    params['threadId'] == 'old' && params['cwd'] == '/project',
    'Resume must use saved thread and project',
  );
  reply(wire, resume, {
    'thread': {'id': 'old'},
  });
  check(await opening == 'old' && session.threadId == 'old', 'Lost thread id');
  check(await session.openThread('chosen') == 'old', 'Reopened same thread');
  check(wire.writes.length == 3, 'Sent extra requests for open thread');

  final sending = fails(
    session.startTurn({
      'input': [
        {'type': 'text', 'text': 'hi'},
      ],
    }, timeout: const Duration(milliseconds: 50)),
  );
  final sent = await at(wire, 3, 'turn/start');
  check((sent['params'] as Map)['threadId'] == 'old', 'Sent to wrong thread');
  check(await sending, 'An unacknowledged turn appeared to succeed');
  check(
    await fails(session.startTurn(const {})),
    'Allowed send after unknown turn outcome',
  );
  check(wire.writes.length == 4, 'Unacknowledged turn was replayed');
  session.close();

  final secondWire = FakeWire();
  final second = CodexSession(CodexRpc(secondWire), cwd: '/fresh');
  final creating = second.openThread(null);
  reply(secondWire, await at(secondWire, 0, 'initialize'), const {});
  final start = await at(secondWire, 2, 'thread/start');
  check((start['params'] as Map)['cwd'] == '/fresh', 'Wrong new-thread cwd');
  reply(secondWire, start, {
    'thread': {'id': 'new'},
  });
  check(await creating == 'new', 'Did not return new thread id');
  second.close();

  for (final resume in [null, 'prior']) {
    final wire = FakeWire();
    final guarded = CodexSession(
      CodexRpc(wire),
      resumeId: resume,
      requiredModelProvider: 'openai',
    );
    final opened = fails(guarded.openThread('gpt-looking'));
    reply(wire, await at(wire, 0, 'initialize'), const {});
    final thread = await at(
      wire,
      2,
      resume == null ? 'thread/start' : 'thread/resume',
    );
    reply(wire, thread, {
      'thread': {'id': resume ?? 'fresh', 'modelProvider': 'fixture-custom'},
    });
    check(await opened, 'Thread used an unexpected provider');
    check(guarded.threadId == null, 'Accepted a thread on another provider');
    check(await fails(guarded.startTurn(const {})), 'Sent on unverified route');
    check(wire.writes.length == 3, 'Forwarded an unverified model turn');
    guarded.close();
  }
}
