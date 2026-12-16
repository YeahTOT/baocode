import '../lib/kernel/codex/codex_discovery.dart';
import '../lib/kernel/codex/codex_rpc.dart';
import 'test_codex_rpc.dart' show FakeWire, check;
import 'test_codex_session.dart' show at, reply;

Future<void> main() async {
  final wire = FakeWire();
  final rpc = CodexRpc(wire);
  final discovery = CodexDiscovery(rpc);
  final models = discovery.models();
  final page = await at(wire, 0, 'model/list');
  check(
    (page['params'] as Map)['includeHidden'] == false,
    'Requested hidden models',
  );
  reply(wire, page, {
    'data': [
      {
        'model': 'current',
        'displayName': 'Current',
        'isDefault': true,
        'defaultReasoningEffort': 'medium',
        'supportedReasoningEfforts': [
          {'reasoningEffort': 'medium', 'description': 'Balanced'},
          {'reasoningEffort': 'high', 'description': 'Thorough'},
        ],
      },
      {'model': 'hidden', 'hidden': true},
    ],
    'nextCursor': 'next',
  });
  final next = await at(wire, 1, 'model/list');
  check((next['params'] as Map)['cursor'] == 'next', 'Lost pagination cursor');
  reply(wire, next, {
    'data': [
      {'model': 'current'},
      {'model': 'other'},
    ],
  });
  final result = await models;
  check(result.map((m) => m.id).join(',') == 'current,other', 'Bad model list');
  check(
    result.first.isDefault && result.first.label == 'Current',
    'Lost default model',
  );
  check(
    result.first.defaultEffort == 'medium' &&
        result.first.efforts.map((e) => e.id).join(',') == 'medium,high' &&
        result.first.efforts.last.description == 'Thorough',
    'Lost server-supplied model effort choices',
  );
  check(result.last.efforts.isEmpty, 'Invented choices for another model');
  final signedOut = discovery.account();
  final read = await at(wire, 2, 'account/read');
  check(
    (read['params'] as Map)['refreshToken'] == false,
    'Read tried to refresh',
  );
  reply(wire, read, {'account': null, 'requiresOpenaiAuth': true});
  check(
    (await signedOut).kind == CodexAccountKind.signedOut,
    'Wrong signed-out state',
  );
  final active = discovery.account();
  reply(wire, await at(wire, 3, 'account/read'), {
    'account': {
      'type': 'chatgpt',
      'planType': 'plus',
      'email': 'fixture@example.invalid',
    },
    'requiresOpenaiAuth': true,
  });
  final identity = await active;
  check(
    identity.kind == CodexAccountKind.chatgpt && identity.plan == 'plus',
    'Wrong active account type',
  );
  final limits = discovery.limits();
  reply(wire, await at(wire, 4, 'account/rateLimits/read'), {
    'rateLimits': {
      'primary': {'usedPercent': 8, 'windowDurationMins': 300, 'resetsAt': 1},
    },
  });
  check((await limits).single.durationMinutes == 300, 'Lost quota window');
  rpc.close();
}
