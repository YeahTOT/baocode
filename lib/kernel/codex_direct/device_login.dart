import 'dart:async';

import 'catalog.dart';
import 'route.dart';
import 'rpc.dart';

enum DeviceLoginOutcome { signedIn, rejected, canceled, expired }

typedef CodexDeviceChallenge = ({
  Uri url,
  String code,
  Future<DeviceLoginOutcome> outcome,
});

const _officialDeviceUrl = 'https://auth.openai.com/codex/device';
final _deviceUserCode = RegExp(r'^[A-Z0-9]{4}-[A-Z0-9]{4}$');

/// Explicit device sign-in on one project host. BaoCode receives only a
/// short-lived interaction code, not credentials. The UI must never open
/// the page or copy the code except in response to separate user actions.
final class CodexDeviceLogin {
  CodexDeviceLogin(this._rpc, this._cwd);

  final CodexDirectRpc _rpc;
  final String _cwd;
  bool _starting = false;
  _Login? _pending;
  final _early = <String, bool>{};

  Future<CodexDeviceChallenge> start() async {
    if (_starting || _pending != null) {
      throw const CodexDirectRpcException('Codex sign-in is already running.');
    }
    _starting = true;
    try {
      await requireStockCodexRoute(_rpc, _cwd);
      if (await readCodexHostAccount(_rpc) != CodexHostAccount.signedOut) {
        throw const CodexDirectRpcException(
          'This Codex host already has a login. Use its official CLI to change accounts.',
        );
      }
      final result = await _rpc.request('account/login/start', {
        'type': 'chatgptDeviceCode',
      });
      if (result case {'loginId': final String id}
          when id.isNotEmpty && id.length <= 128) {
        if (result
            case {
              'type': 'chatgptDeviceCode',
              'verificationUrl': _officialDeviceUrl,
              'userCode': final String code,
            }
            when _deviceUserCode.hasMatch(code)) {
          final pending = _pending = _Login(id);
          pending.timer = Timer(
            const Duration(minutes: 10),
            () => unawaited(_stop(pending, DeviceLoginOutcome.expired)),
          );
          unawaited(
            _rpc.closed.then((_) {
              if (identical(_pending, pending)) {
                _finish(pending, DeviceLoginOutcome.canceled);
              }
            }),
          );
          if (_early[id] case final success?) {
            unawaited(_handle(pending, success));
          }
          return (
            url: Uri.parse(_officialDeviceUrl),
            code: code,
            outcome: pending.result.future,
          );
        }
        await _cancelOnHost(id);
      }
      throw const CodexDirectRpcException(
        'Codex did not return an official device sign-in challenge.',
      );
    } finally {
      _starting = false;
      _early.clear();
    }
  }

  void observe(Map<String, Object?> event) {
    if (event
        case {
          'method': 'account/login/completed',
          'params': {'loginId': final String id, 'success': final bool success},
        }
        when id.isNotEmpty && id.length <= 128) {
      if (_pending case final pending? when pending.id == id) {
        unawaited(_handle(pending, success));
      } else if (_starting && _early.length < 8) {
        _early.putIfAbsent(id, () => success);
      }
    }
  }

  Future<void> cancel() async {
    if (_pending case final pending?) {
      await _stop(pending, DeviceLoginOutcome.canceled);
    }
  }

  Future<void> _handle(_Login pending, bool success) async {
    if (pending.checking || !identical(_pending, pending)) return;
    pending.checking = true;
    var confirmed = false;
    if (success) {
      try {
        await requireStockCodexRoute(_rpc, _cwd);
        confirmed =
            await readCodexHostAccount(_rpc) == CodexHostAccount.chatgpt;
      } on Object {
        // No assumed login if route/account verification no longer works.
      }
    }
    if (identical(_pending, pending)) {
      _finish(
        pending,
        confirmed ? DeviceLoginOutcome.signedIn : DeviceLoginOutcome.rejected,
      );
    }
  }

  void _finish(_Login pending, DeviceLoginOutcome outcome) {
    _pending = null;
    pending.timer?.cancel();
    pending.result.complete(outcome);
  }

  Future<void> _stop(_Login pending, DeviceLoginOutcome outcome) async {
    if (!identical(_pending, pending)) return;
    _finish(pending, outcome);
    await _cancelOnHost(pending.id);
  }

  Future<void> _cancelOnHost(String id) async {
    try {
      await _rpc.request('account/login/cancel', {'loginId': id});
    } on Object {
      // The connection may already be gone. A late event is not accepted.
    }
  }
}

final class _Login {
  _Login(this.id);
  final String id;
  final result = Completer<DeviceLoginOutcome>();
  Timer? timer;
  bool checking = false;
}
