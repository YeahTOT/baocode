import 'dart:async';

import 'package:flutter/material.dart';

import '../../chat/chat_models.dart';
import '../agent_kernel.dart';
import '../kernel_event.dart';
import '../kernel_types.dart';
import 'catalog.dart';
import 'project_runtime.dart';
import 'rpc.dart';
import 'session.dart';

const codexDirectKernelId = 'codex-direct';

/// Internal routing target of the model menu. Not a KernelRegistry agent.
KernelDescriptor directCodexDescriptor(CodexCatalogModel model) =>
    KernelDescriptor(
      id: codexDirectKernelId,
      label: 'Codex',
      icon: Icons.code_rounded,
      description: 'Official Codex App Server',
      create: (context) => CodexDirectKernel(context, model),
    );

final class CodexDirectKernel
    with KernelEventSource
    implements AgentKernel, SelectsModel {
  CodexDirectKernel(this._context, CodexCatalogModel picked) : _picked = picked;

  final KernelContext _context;
  CodexCatalogModel _picked;
  CodexProjectRuntime? _runtime;
  CodexDirectSession? _session;
  Future<void>? _work;
  Future<void> _closing = Future.value();
  bool _disposed = false;
  bool _cancelRequested = false;
  String? _thread;
  String? _clientTurn;
  String? _nativeTurn;
  final _seen = <String>{};
  final _offsets = <String, int>{};
  final _approvals = <String, Object>{};

  @override
  KernelDescriptor get descriptor => directCodexDescriptor(_picked);
  @override
  KernelHealth health = KernelHealth.ready;
  @override
  String? get sessionId => _thread;
  @override
  KernelChoiceSource get model => LocalChoice([
    KernelOption(
      _picked.id,
      _picked.label,
      Icons.code_rounded,
      _picked.slug,
      group: const KernelOptionGroup(codexDirectKernelId, 'Official Codex'),
    ),
  ]);

  void pickModel(CodexCatalogModel chosen) {
    if (_disposed || _thread != null || _clientTurn != null) return;
    _picked = chosen;
    emitInfoChanged();
  }

  @override
  void prepare() {}

  @override
  void release() {}

  @override
  void send(KernelTurn turn) {
    if (_disposed || _clientTurn != null || !_seen.add(turn.id)) return;
    if (_seen.length > 256) _seen.remove(_seen.first);
    _clientTurn = turn.id;
    _nativeTurn = null;
    _cancelRequested = false;
    emit(TurnStarted(nextSeq, turn.id));
    emit(
      ItemUpserted(
        nextSeq,
        turn.id,
        UserMessageItem(text: turn.text, sentAt: DateTime.now()),
      ),
    );
    unawaited(_work = _start(turn));
  }

  Future<void> _start(KernelTurn turn) async {
    try {
      final cwd = _context.cwd;
      if (cwd == null || turn.images.isNotEmpty) {
        throw const CodexDirectRpcException(
          'Official Codex needs a project and text input.',
        );
      }
      if (_runtime == null) {
        health = const KernelHealth(KernelHealthStatus.starting);
        emitInfoChanged();
        final runtime = await CodexProjectRuntime.open(
          cwd,
          onEvent: _event,
          onServerRequest: _request,
        );
        if (_disposed || _clientTurn != turn.id || _cancelRequested) {
          await runtime.close();
          if (!_disposed && _clientTurn == turn.id) _end(interrupted: true);
          return;
        }
        _runtime = runtime;
        unawaited(
          runtime.connection.rpc.closed.then((_) {
            if (_disposed || !identical(_runtime, runtime)) return;
            _runtime = null;
            _session = null;
            _fail(
              'Codex disconnected. No message will be resent automatically.',
            );
          }),
        );
      }
      if (_session == null) {
        final runtime = _runtime!;
        final catalog = await runtime.loadModels();
        if (catalog.account != CodexHostAccount.chatgpt ||
            !catalog.models.any(
              (m) => m.id == _picked.id && m.slug == _picked.slug,
            )) {
          throw const CodexDirectRpcException(
            'The official model is not available to this project login. No input was sent.',
          );
        }
        _session = await runtime.bind(_picked, resumeId: _thread);
        _thread = _session!.threadId;
      }
      if (_disposed || _clientTurn != turn.id) return;
      if (_cancelRequested) {
        _end(interrupted: true);
        return;
      }
      health = KernelHealth.ready;
      emitInfoChanged();
      final text = [turn.text, ...turn.notes].join('\n\n');
      final id = await _session!.sendText(text);
      if (_disposed || _clientTurn != turn.id) return;
      _nativeTurn = id;
      if (_cancelRequested) await _session!.interrupt(id);
    } on Object catch (error) {
      if (!_disposed && _clientTurn == turn.id) {
        _fail(
          error is CodexDirectRpcException
              ? error.message
              : 'Could not communicate with the official Codex App Server.',
        );
      }
    }
  }

  void _event(Map<String, Object?> event) {
    if (_disposed || _clientTurn == null || _thread == null) return;
    final params = event['params'];
    if (params is! Map || params['threadId'] != _thread) return;
    switch (event['method']) {
      case 'turn/started':
        if (params['turn'] case {'id': final String id}) _nativeTurn ??= id;
      case 'item/agentMessage/delta':
        if (params
            case {
              'turnId': final String id,
              'itemId': final String item,
              'delta': final String delta,
            }
            when id == _nativeTurn) {
          final key = 'codex-item:$item';
          if (!_offsets.containsKey(key)) {
            emit(
              ItemUpserted(
                nextSeq,
                key,
                const AssistantTextItem(''),
                streaming: true,
              ),
            );
          }
          final offset = _offsets[key] ?? 0;
          _offsets[key] = offset + delta.length;
          emit(TextDelta(nextSeq, key, offset, delta));
        }
      case 'item/completed':
        if (params
            case {
              'turnId': final String id,
              'item': {
                'id': final String item,
                'type': 'agentMessage',
                'text': final String text,
              },
            }
            when id == _nativeTurn) {
          final key = 'codex-item:$item';
          if (_offsets.containsKey(key)) {
            emit(ItemCompleted(nextSeq, key, item: AssistantTextItem(text)));
          } else {
            emit(ItemUpserted(nextSeq, key, AssistantTextItem(text)));
          }
        }
      case 'turn/completed':
        if (params['turn']
            case {'id': final String id, 'status': final String status}
            when _nativeTurn == id) {
          _session?.finish(id);
          if (status == 'failed') {
            _fail('The official Codex App Server reported a failed turn.');
          } else {
            _end(interrupted: status == 'interrupted');
          }
        }
    }
  }

  void _request(Map<String, Object?> message) {
    final rpc = _runtime?.connection.rpc;
    final id = message['id'];
    if (rpc == null || id == null) return;
    final method = message['method'];
    final params = message['params'];
    final command = method == 'item/commandExecution/requestApproval';
    final file = method == 'item/fileChange/requestApproval';
    if (!command && !file) {
      rpc.replyUnsupported(id);
      return;
    }
    if (_disposed ||
        _nativeTurn == null ||
        params is! Map ||
        params['threadId'] != _thread ||
        params['turnId'] != _nativeTurn) {
      rpc.reply(id, {'decision': 'decline'});
      return;
    }
    final key = 'native-approval:${id.runtimeType}:$id';
    if (_approvals.containsKey(key)) return;
    _approvals[key] = id;
    emit(
      InteractionRequested(
        nextSeq,
        ApprovalRequest(
          id: key,
          title: command
              ? 'Allow this Codex command?'
              : 'Allow this Codex file change?',
          toolName: command ? 'Codex command' : 'Codex file change',
          reason: params['reason'] is String
              ? params['reason'] as String
              : null,
          preview: command && params['command'] is String
              ? CommandPreview(params['command'] as String)
              : null,
        ),
      ),
    );
  }

  @override
  void answer(String requestId, InteractionAnswer answer) {
    final id = _approvals.remove(requestId);
    final rpc = _runtime?.connection.rpc;
    if (id == null || rpc == null || rpc.isClosed) return;
    rpc.reply(id, {
      'decision':
          answer is ApprovalAnswer &&
              answer.decision == ApprovalDecision.allowOnce
          ? 'accept'
          : 'decline',
    });
    emit(InteractionResolved(nextSeq, requestId));
  }

  @override
  void cancel() {
    if (_clientTurn == null) return;
    _cancelRequested = true;
    final session = _session;
    final id = _nativeTurn;
    if (session != null && id != null) {
      unawaited(session.interrupt(id).catchError((Object _) {}));
    }
  }

  void _fail(String problem) {
    health = KernelHealth(KernelHealthStatus.failed, message: problem);
    emitInfoChanged();
    if (_clientTurn != null) {
      emit(
        ItemUpserted(
          nextSeq,
          'codex-error:$_clientTurn',
          NoticeItem(NoticeKind.error, problem),
        ),
      );
      _end(interrupted: true);
    }
  }

  void _end({required bool interrupted}) {
    final id = _clientTurn;
    if (id == null) return;
    for (final key in _approvals.keys) {
      emit(InteractionResolved(nextSeq, key));
    }
    _approvals.clear();
    _offsets.clear();
    _clientTurn = null;
    _nativeTurn = null;
    emit(TurnEnded(nextSeq, id, interrupted: interrupted));
  }

  @override
  void restart() {
    if (_disposed || _clientTurn != null) return;
    _reset();
    health = KernelHealth.ready;
    emitInfoChanged();
  }

  void _reset() {
    final runtime = _runtime;
    _session = null;
    _runtime = null;
    if (runtime != null) {
      _closing = runtime.close().catchError((Object _) {});
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _reset();
    closeEvents();
  }

  @override
  Future<void> get stopped async {
    await _work;
    await _closing;
  }
}
