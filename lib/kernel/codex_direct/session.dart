import 'dart:isolate';

import 'catalog.dart';
import 'images.dart';
import 'route.dart';
import 'rpc.dart';

/// A native thread bound to its original project process and selected
/// official model. This layer offers no retry or alternate inference path.
final class CodexDirectSession {
  CodexDirectSession._(
    this._rpc,
    this._cwd,
    this._model,
    this.threadId,
    this._verifyIdentity,
  );

  final CodexDirectRpc _rpc;
  final String _cwd;
  final String _model;
  final Future<void> Function()? _verifyIdentity;
  final String threadId;
  bool _sending = false;
  bool _uncertain = false;
  final _earlyFinished = <String>{};
  String? _activeTurn;

  /// [model] is the wire slug selected from this connection's catalog.
  /// For restoration, [resumeId] must come from BaoCode's own project index.
  static Future<CodexDirectSession> open({
    required CodexDirectRpc rpc,
    required String cwd,
    required String model,
    String? resumeId,
    Future<void> Function()? verifyIdentity,
    bool Function(String expected, String actual)? samePath,
  }) async {
    if (cwd.isEmpty || model.isEmpty || resumeId == '') {
      throw const CodexDirectRpcException('Invalid Codex session settings.');
    }
    await _requireOfficialChatGpt(rpc, cwd);
    await verifyIdentity?.call();
    final result = await rpc.request(
      resumeId == null ? 'thread/start' : 'thread/resume',
      {
        'cwd': cwd,
        'model': model,
        'modelProvider': 'openai',
        'sandbox': 'workspace-write',
        'approvalPolicy': 'on-request',
        if (resumeId != null) ...{'threadId': resumeId, 'excludeTurns': true},
      },
    );
    if (result case {
      'cwd': final String openedAt,
      'model': final String actualModel,
      'modelProvider': 'openai',
      'thread': {
        'id': final String threadId,
        'cwd': final String threadCwd,
        'modelProvider': 'openai',
      },
    }) {
      bool matches(String path) => samePath?.call(cwd, path) ?? cwd == path;
      if (threadId.isNotEmpty &&
          (resumeId != null || actualModel == model) &&
          (resumeId == null || resumeId == threadId) &&
          matches(openedAt) &&
          matches(threadCwd)) {
        return CodexDirectSession._(rpc, cwd, model, threadId, verifyIdentity);
      }
    }
    throw const CodexDirectRpcException(
      'Codex returned a thread from a different provider or project.',
    );
  }

  /// Send once. Revalidate the host login and effective project route as
  /// close as possible to the send. A failed request must not be replayed.
  Future<String> sendText(
    String text, {
    String? effort,
    List<CodexImage> images = const [],
    Future<void> Function()? beforeTurnStart,
  }) async {
    if (_uncertain) {
      throw const CodexInputNotSent(
        'The last Codex send is unconfirmed. Reopen this conversation before sending again.',
      );
    }
    if (_sending ||
        _activeTurn != null ||
        (text.trim().isEmpty && images.isEmpty)) {
      throw const CodexInputNotSent(
        'Codex already has an active turn or the input is empty.',
      );
    }
    _sending = true;
    try {
      final List<Map<String, Object?>> nativeImages;
      try {
        nativeImages = images.isEmpty
            ? const <Map<String, Object?>>[]
            : await Isolate.run(() => encodeCodexImageInput(images));
        await _requireOfficialChatGpt(_rpc, _cwd);
        await _verifyIdentity?.call();
      } on Object catch (error) {
        throw CodexInputNotSent(
          error is CodexDirectRpcException
              ? error.message
              : 'Codex could not validate the project host before sending.',
        );
      }
      if (beforeTurnStart != null) {
        try {
          await beforeTurnStart();
        } on CodexInputNotSent {
          rethrow;
        } on Object {
          throw const CodexInputNotSent(
            'BaoCode could not save its Codex history index. Nothing was sent.',
          );
        }
      }
      try {
        final response = await _rpc.request('turn/start', {
          'threadId': threadId,
          'cwd': _cwd,
          'model': _model,
          'effort': ?effort,
          'input': [
            if (text.trim().isNotEmpty) {'type': 'text', 'text': text},
            ...nativeImages,
          ],
        });
        if (response['turn'] case {'id': final String turnId}
            when turnId.isNotEmpty) {
          if (!_earlyFinished.contains(turnId)) _activeTurn = turnId;
          return turnId;
        }
        throw const CodexDirectRpcException(
          'Invalid official Codex turn response.',
        );
      } on Object {
        _uncertain = true;
        rethrow;
      }
    } finally {
      _sending = false;
      _earlyFinished.clear();
    }
  }

  /// Called on a matching terminal event from the same native thread.
  void finish(String turnId) {
    if (_activeTurn == turnId) {
      _activeTurn = null;
    } else if (_sending && _earlyFinished.length < 64) {
      _earlyFinished.add(turnId);
    }
  }

  Future<void> interrupt(String turnId) async {
    if (_activeTurn != turnId) {
      throw const CodexDirectRpcException(
        'The Codex turn is no longer active.',
      );
    }
    await _rpc.request('turn/interrupt', {
      'threadId': threadId,
      'turnId': turnId,
    });
  }
}

Future<void> _requireOfficialChatGpt(CodexDirectRpc rpc, String cwd) async {
  await requireStockCodexRoute(rpc, cwd);
  if (await readCodexHostAccount(rpc) != CodexHostAccount.chatgpt) {
    throw const CodexDirectRpcException(
      'Sign in to ChatGPT on this project host. Nothing was sent.',
    );
  }
}
