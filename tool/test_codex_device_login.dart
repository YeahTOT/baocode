import '../lib/kernel/codex/codex_device_login.dart';
import '../lib/kernel/codex/codex_rpc.dart';
import 'test_codex_rpc.dart' show FakeWire, check, fails;
import 'test_codex_session.dart' show at, reply;

void completion(FakeWire wire, String id, bool success) => wire.input.add({
  'method': 'account/login/completed',
  'params': {'loginId': id, 'success': success},
});

const challenge = {
  'type': 'chatgptDeviceCode',
  'loginId': 'fixture-login',
  'userCode': 'CODE-12345',
  'verificationUrl': 'https://auth.openai.com/codex/device',
};

Future<void> main() async {
  final wire = FakeWire();
  final rpc = CodexRpc(wire);
  final flow = CodexDeviceLogin(rpc);
  check(wire.writes.isEmpty, 'Login started before the explicit begin call');
  final starting = flow.begin();
  final start = await at(wire, 0, 'account/login/start');
  check(
    (start['params'] as Map)['type'] == 'chatgptDeviceCode',
    'Requested the wrong sign-in method',
  );
  completion(wire, 'not-this-login', false);
  completion(wire, 'fixture-login', true);
  reply(wire, start, challenge);
  final ready = await starting;
  check(ready?.code == 'CODE-12345', 'Lost the valid device code');
  check(await flow.completed, 'Ignored the matching early completion');
  rpc.close();

  final badWire = FakeWire();
  final badRpc = CodexRpc(badWire);
  final bad = CodexDeviceLogin(badRpc);
  final rejected = fails(bad.begin());
  reply(badWire, await at(badWire, 0, 'account/login/start'), {
    ...challenge,
    'verificationUrl': 'https://auth.openai.com@proxy.invalid/codex/device',
  });
  check(await rejected, 'Exposed a lookalike authorization URL');
  final canceled = await at(badWire, 1, 'account/login/cancel');
  check(
    (canceled['params'] as Map)['loginId'] == 'fixture-login',
    'Wrong cancel ID',
  );
  reply(badWire, canceled, {'status': 'canceled'});
  check(!await bad.completed, 'Rejected flow could still succeed');
  badRpc.close();

  final cancelWire = FakeWire();
  final cancelRpc = CodexRpc(cancelWire);
  final cancel = CodexDeviceLogin(cancelRpc);
  final pending = cancel.begin();
  final willCancel = await at(cancelWire, 0, 'account/login/start');
  cancel.cancel();
  reply(cancelWire, willCancel, challenge);
  check(await pending == null, 'Returned a code after the dialog was canceled');
  final late = await at(cancelWire, 1, 'account/login/cancel');
  reply(cancelWire, late, {'status': 'canceled'});
  completion(cancelWire, 'fixture-login', true);
  check(!await cancel.completed, 'Canceled flow accepted late success');
  cancelRpc.close();
}
