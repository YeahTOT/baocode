import 'dart:async';

import 'codex_rpc.dart';

typedef CodexDeviceChallenge = ({String code, Uri url});

/// A single explicit managed sign-in on this App Server connection. It never
/// transfers credentials or opens a browser. The caller renders the returned
/// challenge in memory and confirms the account independently after success.
final class CodexDeviceLogin {
  CodexDeviceLogin(this._rpc);

  final CodexRpc _rpc;
  final _done = Completer<bool>();
  final _early = <String, bool>{};
  StreamSubscription<Map<String, Object?>>? _events;
  Timer? _deadline;
  String? _id;
  bool _started = false;
  bool _canceled = false;

  Future<bool> get completed => _done.future;

  static const _officialPage = 'https://auth.openai.com/codex/device';
  static final _userCode = RegExp(r'^[A-Za-z0-9-]{3,32}$');

  Future<CodexDeviceChallenge?> begin() async {
    if (_started || _done.isCompleted) return null;
    _started = true;
    _events = _rpc.events.listen(_receive, onDone: () => _finish(false));
    try {
      final reply = await _rpc.request('account/login/start', {
        'type': 'chatgptDeviceCode',
      });
      final id = reply['loginId'];
      if (id is! String || id.isEmpty || id.length > 64) {
        throw const FormatException('Codex returned no sign-in ID');
      }
      _id = id;
      if (_canceled || _done.isCompleted) {
        _cancelHost(id);
        return null;
      }
      final code = reply['userCode'];
      if (reply['type'] != 'chatgptDeviceCode' ||
          reply['verificationUrl'] != _officialPage ||
          code is! String ||
          !_userCode.hasMatch(code)) {
        cancel();
        throw const FormatException('Codex returned an invalid sign-in page');
      }
      if (_early[id] case final success?) {
        _finish(success);
      } else {
        _early.clear();
        _deadline = Timer(const Duration(minutes: 10), cancel);
      }
      return (code: code, url: Uri.parse(_officialPage));
    } on Object {
      _finish(false);
      rethrow;
    }
  }

  void _receive(Map<String, Object?> frame) {
    if (_done.isCompleted ||
        frame.containsKey('id') ||
        frame['method'] != 'account/login/completed') {
      return;
    }
    final params = frame['params'];
    if (params is! Map) return;
    final id = params['loginId'];
    final success = params['success'];
    if (id is! String || id.length > 64 || success is! bool) return;
    final mine = _id;
    if (mine == null) {
      // A response and its event can arrive in the same stdout chunk.
      if (_early.length < 8) _early.putIfAbsent(id, () => success);
    } else if (mine == id) {
      _finish(success);
    }
  }

  void cancel() {
    if (_done.isCompleted) return;
    _canceled = true;
    _finish(false);
    if (_id case final id?) _cancelHost(id);
  }

  void _finish(bool success) {
    if (_done.isCompleted) return;
    _deadline?.cancel();
    unawaited(_events?.cancel());
    _early.clear();
    _done.complete(success);
  }

  void _cancelHost(String id) {
    unawaited(
      _rpc
          .request('account/login/cancel', {'loginId': id})
          .then<void>((_) {}, onError: (Object _) {}),
    );
  }
}
