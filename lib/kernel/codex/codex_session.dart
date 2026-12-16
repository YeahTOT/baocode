import 'codex_rpc.dart';

/// The server selected a native thread on a different or unknown provider.
final class CodexRouteMismatch implements Exception {
  const CodexRouteMismatch();
}

/// An App Server connection scoped to one project and one Codex thread.
final class CodexSession {
  CodexSession(
    this._rpc, {
    this.cwd,
    this.resumeId,
    this.requiredModelProvider,
  });

  final CodexRpc _rpc;
  final String? cwd;
  final String? resumeId;
  final String? requiredModelProvider;
  String? _threadId;
  Future<void>? _initializing;
  Future<String>? _opening;
  bool _turnOutcomeUnknown = false;

  String? get threadId => _threadId;
  bool get turnOutcomeUnknown => _turnOutcomeUnknown;

  Future<String> openThread(String? model) => _opening ??= _open(model);

  Future<void> initialize() => _initializing ??= _initialize();

  Future<void> _initialize() async {
    await _rpc.request('initialize', {
      'clientInfo': {'name': 'baocode', 'version': '1.0.0'},
    });
    _rpc.notify('initialized');
  }

  Future<String> _open(String? model) async {
    await initialize();
    final result = await _rpc.request(
      resumeId == null ? 'thread/start' : 'thread/resume',
      {
        if (cwd != null) 'cwd': cwd,
        if (resumeId != null) 'threadId': resumeId,
        if (resumeId == null && model != null) 'model': model,
        if (resumeId == null) 'modelProvider': ?requiredModelProvider,
      },
    );
    final thread = result['thread'];
    final id = thread is Map ? thread['id'] : null;
    if (id is! String || id.isEmpty || (resumeId != null && id != resumeId)) {
      throw const FormatException('App Server returned an unexpected thread');
    }
    if (requiredModelProvider != null &&
        (thread is! Map || thread['modelProvider'] != requiredModelProvider)) {
      throw const CodexRouteMismatch();
    }
    return _threadId = id;
  }

  Future<String> startTurn(
    Map<String, Object?> params, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final id = _threadId;
    if (id == null || _turnOutcomeUnknown) {
      throw StateError('Reopen the Codex thread before sending another turn');
    }
    // If a mutation times out or its reply is unusable, the server may
    // already have acted. Do not send again on this connection.
    _turnOutcomeUnknown = true;
    final result = await _rpc.request('turn/start', {
      ...params,
      'threadId': id,
    }, timeout: timeout);
    final turn = result['turn'];
    final turnId = turn is Map ? turn['id'] : null;
    if (turnId is! String || turnId.isEmpty) {
      throw const FormatException('App Server did not identify the turn');
    }
    _turnOutcomeUnknown = false;
    return turnId;
  }

  void close() => _rpc.close();
}
