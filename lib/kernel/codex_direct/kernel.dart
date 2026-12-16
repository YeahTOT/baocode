import 'dart:async';

import 'package:flutter/material.dart';

import '../../chat/chat_models.dart';
import '../../remote/remote_location.dart';
import '../agent_kernel.dart';
import '../kernel_event.dart';
import '../kernel_types.dart';
import 'catalog.dart';
import 'diff.dart';
import 'history.dart';
import 'idle_release.dart';
import 'interactions.dart';
import 'native_catalog.dart';
import 'owned_threads.dart';
import 'project_runtime.dart';
import 'route.dart';
import 'rpc.dart';
import 'session.dart';
import 'usage.dart';

const codexDirectKernelId = 'codex-direct';

/// Internal routing target of the model menu. Not a KernelRegistry agent.
KernelDescriptor directCodexDescriptor(
  CodexCatalogModel model, {
  CodexModelTuning? tuning,
}) => KernelDescriptor(
  id: codexDirectKernelId,
  label: 'Codex',
  icon: Icons.code_rounded,
  description: 'Official Codex App Server',
  create: (context) => CodexDirectKernel(context, model, tuning: tuning),
  catalog: const NativeCodexCatalog(),
);

final nativeCodexHistoryDescriptor = KernelDescriptor(
  id: codexDirectKernelId,
  label: 'Codex',
  icon: Icons.code_rounded,
  description: 'Official Codex App Server',
  catalog: const NativeCodexCatalog(),
  create: (context) {
    if (context.resume case final CodexThreadRecord record) {
      return CodexDirectKernel(
        context,
        record.owned.model,
        restored: record.owned,
      );
    }
    throw StateError('Native Codex history requires an owned thread record.');
  },
);

final class CodexDirectKernel
    with KernelEventSource
    implements
        AgentKernel,
        SelectsModel,
        SelectsEffort,
        LoadsHistory,
        ReportsContext,
        ReportsUsage {
  CodexDirectKernel(this._context, this._picked, {this.restored, this._tuning})
    : _thread = restored?.id;

  final KernelContext _context;
  final CodexOwnedThread? restored;
  String? _accountTag;
  String? _historyCursor;
  bool _initialHistoryRead = false;
  Future<void>? _readingHistory;
  Future<CodexDirectSession>? _opening;
  final _historyCursorSeen = <String>{};
  final _historyMessageIds = <String>{};

  CodexCatalogModel _picked;
  CodexModelTuning? _tuning;
  String? _pickedEffort;
  bool get acceptsNativeImages => _tuning?.images == true;

  @override
  late final ModelSetting effort = _CodexEffort(this);

  String? get _rememberedEffort =>
      _pickedEffort ??
      _context.settings[modelSettingKey(KernelChoiceKind.effort, _picked.id)] ??
      (restored == null
          ? null
          : _context.settings[KernelChoiceKind.effort.name]);

  String? get _effectiveEffort {
    final wanted = _rememberedEffort;
    final tuning = _tuning;
    return tuning?.options.contains(wanted) == true
        ? wanted
        : tuning?.defaultValue;
  }

  CodexProjectRuntime? _runtime;
  CodexDirectSession? _session;
  Future<void>? _work;
  Future<void> _closing = Future.value();
  bool _disposed = false;
  bool _cancelRequested = false;
  bool _modelAvailable = false;
  String? _thread;
  String? _clientTurn;
  String? _nativeTurn;
  late final _idle = CodexIdleRelease(
    canRelease: () =>
        _runtime != null &&
        _clientTurn == null &&
        _opening == null &&
        _readingHistory == null &&
        _usageReading == null &&
        _accountTag != null &&
        _thread != null,
    release: _reset,
  );
  final _seen = <String>{};
  final _offsets = <String, int>{};
  final _approvals = <String, Object>{};
  final _questions = <String, (Object, List<CodexQuestion>)>{};
  final _fileEdits = <String, List<String>>{};
  final _patchItems = <String>{};
  CodexDiffPreviewState _diff = CodexDiffPreviewState();
  final _commands = <String, (String, String)>{};
  List<RateLimitWindow> _limits = const [];
  Future<void>? _usageReading;
  DateTime? _lastUsageRead;

  @override
  int contextWindow = 0;

  @override
  List<RateLimitWindow> get accountLimits => _limits;

  @override
  String? get usageAccount => null;

  @override
  Future<void> refreshUsage({bool force = false}) {
    final runtime = _runtime;
    if (runtime == null || _disposed) return Future.value();
    final last = _lastUsageRead;
    if (!force &&
        last != null &&
        DateTime.now().difference(last) < const Duration(minutes: 1)) {
      return Future.value();
    }
    return _usageReading ??= _refreshUsage(runtime)
        .whenComplete(() => _usageReading = null);
  }

  Future<void> _refreshUsage(CodexProjectRuntime runtime) async {
    emit(
      StatsReported(
        nextSeq,
        UsageStats(limits: _limits, limitsState: LimitsState.checking),
      ),
    );
    try {
      final rpc = runtime.connection.rpc;
      await requireStockCodexRoute(rpc, runtime.cwd);
      await _verifyOwner(runtime, _accountTag, allowUnknown: false);
      final usage = await rpc.request('account/rateLimits/read', {});
      if (_disposed || !identical(_runtime, runtime)) return;
      _limits = [
        for (final window in parseCodexRateLimits(usage))
          RateLimitWindow(
            window.label,
            window.fraction,
            resetsAt: window.resetsAt,
          ),
      ];
      _lastUsageRead = DateTime.now();
      emit(
        StatsReported(
          nextSeq,
          UsageStats(
            limits: _limits,
            limitsState: _limits.isEmpty
                ? LimitsState.unavailable
                : LimitsState.idle,
          ),
        ),
      );
    } on Object {
      if (!_disposed && identical(_runtime, runtime)) {
        _limits = const [];
        emit(
          StatsReported(
            nextSeq,
            const UsageStats(limitsState: LimitsState.unavailable),
          ),
        );
      }
    }
  }

  @override
  KernelDescriptor get descriptor => restored == null
      ? directCodexDescriptor(_picked)
      : nativeCodexHistoryDescriptor;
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

  void pickModel(CodexCatalogModel chosen, {CodexModelTuning? tuning}) {
    if (_disposed || _thread != null || _clientTurn != null) return;
    _picked = chosen;
    _tuning = tuning;
    _pickedEffort = null;
    emitInfoChanged();
  }

  @override
  void prepare() {
    _idle.show();
    if (restored != null && !_initialHistoryRead) unawaited(loadEarlier());
  }

  @override
  bool get loadingHistory => restored != null && !_initialHistoryRead;

  @override
  bool get hasEarlierHistory => _historyCursor != null;

  @override
  bool get loadingEarlier => _readingHistory != null;

  @override
  Future<void> loadEarlier() {
    if (_disposed ||
        (restored == null && _historyCursor == null) ||
        (_initialHistoryRead && _historyCursor == null)) {
      return Future.value();
    }
    return _readingHistory ??= _readHistory().whenComplete(() {
      _readingHistory = null;
      _initialHistoryRead = true;
      _idle.reconsider();
      if (!_disposed) emitInfoChanged();
    });
  }

  Future<void> _readHistory() async {
    try {
      final session = await _ensureBound();
      if (_disposed) return;
      final runtime = _runtime!;
      await _verifyOwner(runtime, _accountTag, allowUnknown: false);
      final page = await readCodexTextHistory(
        runtime.connection.rpc,
        session.threadId,
        cursor: _historyCursor,
      );
      if (_disposed || !identical(_runtime, runtime)) return;
      if (page.nextCursor case final next? when !_historyCursorSeen.add(next)) {
        _historyCursor = null;
        throw const CodexDirectRpcException(
          'The native history cursor repeated.',
        );
      }
      _historyCursor = page.nextCursor;
      emit(
        HistoryPrepended(nextSeq, [
          for (final message in page.messages)
            if (_historyMessageIds.add('codex-item:${message.id}'))
              (
                'codex-item:${message.id}',
                message.user
                    ? UserMessageItem(text: message.text)
                    : AssistantTextItem(message.text),
              ),
        ]),
      );
      health = KernelHealth.ready;
    } on Object catch (error) {
      if (_disposed) return;
      _fail(
        error is CodexDirectRpcException ? error.message : 'Could not read this conversation from the official Codex App Server.',
      );
    }
  }

  @override
  Future<void> loadUntil(String promptUuid) async {
    for (var page = 0; page < 32 && hasEarlierHistory && !_disposed; page++) {
      final before = _historyCursor;
      await loadEarlier();
      if (before == _historyCursor || _historyMessageIds.contains(promptUuid)) {
        break;
      }
    }
  }

  @override
  Future<List<({String promptUuid, int occurrences})>> searchEarlier(
    RegExp pattern,
  ) async {
    if (_historyCursor == null || _runtime == null || _thread == null) {
      return [];
    }
    try {
      final runtime = _runtime!;
      await _verifyOwner(runtime, _accountTag, allowUnknown: false);
      final found = <({String promptUuid, int occurrences})>[];
      var cursor = _historyCursor;
      final seen = <String>{};
      for (
        var page = 0;
        page < 8 && cursor != null && seen.add(cursor);
        page++
      ) {
        final results = await readCodexTextHistory(
          runtime.connection.rpc,
          _thread!,
          cursor: cursor,
        );
        for (final message in results.messages.reversed) {
          if (!message.user) continue;
          final count = pattern.allMatches(message.text).length;
          if (count > 0) {
            found.add((
              promptUuid: 'codex-item:${message.id}',
              occurrences: count,
            ));
          }
        }
        cursor = results.nextCursor;
      }
      return found.reversed.toList();
    } on Object {
      return [];
    }
  }

  @override
  void release() => _idle.hide();

  @override
  void send(KernelTurn turn) {
    if (_disposed || _clientTurn != null || !_seen.add(turn.id)) return;
    if (_seen.length > 256) _seen.remove(_seen.first);
    _clientTurn = turn.id;
    _idle.reconsider();
    _nativeTurn = null;
    _cancelRequested = false;
    emit(TurnStarted(nextSeq, turn.id));
    emit(
      ItemUpserted(
        nextSeq,
        turn.id,
        UserMessageItem(
          text: turn.text,
          images: turn.images,
          sentAt: DateTime.now(),
        ),
      ),
    );
    unawaited(_work = _start(turn));
  }

  /// Set by the composer; only called after we know turn/start was never sent.
  bool Function(KernelTurn turn)? restoreUnsentDraft;

  Future<void> _start(KernelTurn turn) async {
    var attemptedSend = false;
    try {
      final cwd = _context.cwd;
      if (cwd == null) {
        throw const CodexDirectRpcException('Official Codex needs a project.');
      }
      final session = await _ensureBound();
      if (_disposed || _clientTurn != turn.id) return;
      if (_cancelRequested) {
        _end(interrupted: true);
        return;
      }
      health = KernelHealth.ready;
      emitInfoChanged();
      if (!_modelAvailable) {
        throw const CodexDirectRpcException(
          'This official model is no longer listed. Choose an available model in a new chat.',
        );
      }
      if (!acceptsNativeImages && turn.images.isNotEmpty) {
        throw const CodexDirectRpcException(
          'This official Codex model does not accept images. The message was not sent.',
        );
      }
      attemptedSend = true;
      final id = await session.sendText(
        turn.text,
        effort: _effectiveEffort,
        beforeTurnStart: () async {
          final tag = _accountTag;
          if (tag == null) {
            throw const CodexInputNotSent(
              'Codex could not verify the project account. Nothing was sent.',
            );
          }
          // Save only the verified thread ID before a request whose outcome
          // could become ambiguous. Do not store the prompt or replay it.
          await CodexHistoryProfile.current.threads.keep(
            CodexOwnedThread(
              id: session.threadId,
              project: cwd,
              accountTag: tag,
              model: _picked,
              updatedAt: DateTime.now(),
            ),
          );
          if (_disposed || _clientTurn != turn.id || _cancelRequested) {
            throw const CodexInputNotSent(
              'The Codex send was stopped before submitting the prompt.',
            );
          }
        },
        images: [
          for (final image in turn.images)
            (bytes: image.bytes, mediaType: image.mediaType),
        ],
      );
      if (_disposed || _clientTurn != turn.id) return;
      _nativeTurn = id;
      if (_cancelRequested) await _session!.interrupt(id);
    } on Object catch (error) {
      if (!_disposed && _clientTurn == turn.id) {
        if ((!attemptedSend || error is CodexInputNotSent) &&
            restoreUnsentDraft?.call(turn) == true) {
          emit(ItemRemoved(nextSeq, turn.id));
        }
        _fail(
          error is CodexDirectRpcException
              ? error.message
              : 'Could not communicate with the official Codex App Server.',
        );
      }
    }
  }

  Future<CodexDirectSession> _ensureBound() {
    if (_session case final session?) return Future.value(session);
    return _opening ??= _bind().whenComplete(() => _opening = null);
  }

  Future<CodexDirectSession> _bind() async {
    final cwd = _context.cwd;
    if (cwd == null || (restored != null && restored!.project != cwd)) {
      throw const CodexDirectRpcException(
        'This is not the original Codex project.',
      );
    }
    var runtime = _runtime;
    if (runtime == null) {
      await _closing;
      if (_disposed) {
        throw const CodexDirectRpcException(
          'The Codex conversation was closed.',
        );
      }
      health = const KernelHealth(KernelHealthStatus.starting);
      emitInfoChanged();
      runtime = await CodexProjectRuntime.open(
        cwd,
        onEvent: _event,
        onServerRequest: _request,
      );
      if (_disposed) {
        await runtime.close();
        throw const CodexDirectRpcException(
          'The Codex conversation was closed.',
        );
      }
      _runtime = runtime;
      final current = runtime;
      unawaited(
        current.connection.rpc.closed.then((_) {
          if (_disposed || !identical(_runtime, current)) return;
          _runtime = null;
          _session = null;
          _fail('Codex disconnected. No message will be resent automatically.');
        }),
      );
    }
    final catalog = await runtime.loadModels();
    _tuning = catalog.tuning[_picked.id];
    _modelAvailable =
        catalog.account == CodexHostAccount.chatgpt &&
        catalog.models.any((m) => m.id == _picked.id && m.slug == _picked.slug);
    if (_thread == null) {
      if (!_modelAvailable) {
        throw const CodexDirectRpcException(
          'The official model is not available to this project login. No input was sent.',
        );
      }
      _accountTag = await runtime.accountTag(
        CodexHistoryProfile.current.accounts,
      );
    } else {
      _accountTag ??= restored?.accountTag;
    }
    final current = runtime;
    final expected = _accountTag;
    final isNew = _thread == null;
    final bound = await current.bind(
      _picked,
      resumeId: _thread,
      verifyIdentity: () =>
          _verifyOwner(current, expected, allowUnknown: isNew),
    );
    if (_disposed || !identical(_runtime, current)) {
      throw const CodexDirectRpcException('The Codex conversation was closed.');
    }
    _thread = bound.threadId;
    return _session = bound;
  }

  Future<void> _verifyOwner(
    CodexProjectRuntime runtime,
    String? expected, {
    required bool allowUnknown,
  }) async {
    if (expected == null && allowUnknown) return;
    if (expected == null ||
        await runtime.accountTag(CodexHistoryProfile.current.accounts) !=
            expected) {
      throw const CodexDirectRpcException(
        'The original ChatGPT account and project host are needed for this Codex conversation.',
      );
    }
  }

  void _showDiff(String diff) {
    final runtime = _runtime;
    final clientTurn = _clientTurn;
    if (runtime == null || clientTurn == null) return;
    final paths = RemoteLocation.pathsOf(runtime.location);
    _diff.replace(diff);
    final partialNotice = 'codex-diff-partial:$clientTurn';
    if (_diff.current.partial) {
      emit(
        ItemUpserted(
          nextSeq,
          partialNotice,
          const NoticeItem(
            NoticeKind.warning,
            'This Codex diff preview is partial. For the full change, open Source Control on the same project host.',
          ),
        ),
      );
    } else {
      emit(ItemRemoved(nextSeq, partialNotice));
    }
    final live = <String>{};
    for (final patch in _diff.current.files) {
      final absolute = paths.join(runtime.cwd, patch.path);
      if (!paths.isWithin(runtime.cwd, absolute)) continue;
      final key = 'codex-diff:$clientTurn:${patch.path}';
      live.add(key);
      emit(
        ItemUpserted(
          nextSeq,
          key,
          CodeDiffItem(
            fileName: paths.basename(absolute),
            directory: paths.dirname(absolute),
            lines: [
              for (final line in patch.lines)
                DiffLine(
                  switch (line.kind) {
                    CodexDiffKind.context => DiffLineType.context,
                    CodexDiffKind.added => DiffLineType.added,
                    CodexDiffKind.removed => DiffLineType.removed,
                  },
                  line.number,
                  line.text,
                ),
            ],
          ),
        ),
      );
    }
    for (final old in _patchItems.difference(live)) {
      emit(ItemRemoved(nextSeq, old));
    }
    _patchItems
      ..clear()
      ..addAll(live);
  }

  void _reportPatches() {
    if (_diff.current.partial) return;
    final runtime = _runtime;
    if (runtime == null) return;
    final paths = RemoteLocation.pathsOf(runtime.location);
    for (final patch in _diff.current.files) {
      final absolute = paths.join(runtime.cwd, patch.path);
      if (!paths.isWithin(runtime.cwd, absolute)) continue;
      emit(
        FileEdited(
          nextSeq,
          FileChange(
            path: absolute,
            added: patch.added,
            removed: patch.removed,
            tracked: false,
            kind: switch (patch.kind) {
              CodexChangeKind.created => FileChangeKind.added,
              CodexChangeKind.modified => FileChangeKind.modified,
              CodexChangeKind.deleted => FileChangeKind.deleted,
            },
          ),
          turnId: _clientTurn,
        ),
      );
    }
  }

  String _tail(String text) =>
      text.length > 8192 ? text.substring(text.length - 8192) : text;

  void _command(
    String id,
    String command,
    String output,
    CommandStatus status,
  ) {
    emit(
      ItemUpserted(
        nextSeq,
        'codex-command:$id',
        TerminalItem(command: command, output: _tail(output), status: status),
      ),
    );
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
      case 'turn/diff/updated':
        if (params case {'turnId': final String id, 'diff': final String diff}
            when id == _nativeTurn) {
          _showDiff(diff);
        }
      case 'thread/tokenUsage/updated':
        if (parseCodexContext(params['tokenUsage']) case final snapshot?
            when params['turnId'] == _nativeTurn) {
          contextWindow = snapshot.window;
          emit(
            UsageReported(
              nextSeq,
              ContextUsage(window: snapshot.window, used: snapshot.used),
            ),
          );
        }
      case 'item/started':
        if (params
            case {
              'turnId': final String turn,
              'item': {
                'type': 'commandExecution',
                'id': final String id,
                'command': final String command,
              },
            }
            when turn == _nativeTurn && _commands.length < 64) {
          _commands[id] = (command, '');
          _command(id, command, '', CommandStatus.running);
        }
        if (params
            case {
              'turnId': final String turn,
              'item': {
                'type': 'fileChange',
                'id': final String id,
                'changes': final List changes,
              },
            }
            when turn == _nativeTurn && _fileEdits.length < 64) {
          _fileEdits[id] = [
            for (final entry in changes.take(12))
              if (entry case {'path': final String path}
                  when path.length <= 1024)
                path,
          ];
        }
      case 'item/commandExecution/outputDelta':
        if (params
            case {
              'turnId': final String turn,
              'itemId': final String id,
              'delta': final String delta,
            }
            when turn == _nativeTurn) {
          if (_commands[id] case (final command, final previous)) {
            final output = _tail(previous + delta);
            _commands[id] = (command, output);
            _command(id, command, output, CommandStatus.running);
          }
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
        if (params
            case {
              'turnId': final String turn,
              'item': {
                'type': 'commandExecution',
                'id': final String id,
                'command': final String command,
                'status': final String status,
              },
            }
            when turn == _nativeTurn) {
          final old = _commands.remove(id);
          final item = params['item'] as Map;
          final output = item['aggregatedOutput'];
          _command(
            id,
            command,
            output is String ? output : old?.$2 ?? '',
            status == 'completed' &&
                    (item['exitCode'] == null || item['exitCode'] == 0)
                ? CommandStatus.succeeded
                : CommandStatus.failed,
          );
        }
      case 'turn/completed':
        if (params['turn']
            case {'id': final String id, 'status': final String status}
            when _nativeTurn == id) {
          _session?.finish(id);
          _reportPatches();
          unawaited(refreshUsage());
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
    final question = method == 'item/tool/requestUserInput';
    if (!command && !file && !question) {
      rpc.replyUnsupported(id);
      return;
    }
    if (_disposed ||
        _nativeTurn == null ||
        params is! Map ||
        params['threadId'] != _thread ||
        params['turnId'] != _nativeTurn) {
      rpc.reply(id, question ? {'answers': {}} : {'decision': 'decline'});
      return;
    }
    if (question) {
      final prompts = parseCodexQuestions(params);
      if (prompts == null || _questions.length >= 8) {
        rpc.reply(id, {'answers': {}});
        return;
      }
      final key = 'native-question:${id.runtimeType}:$id';
      if (_questions.containsKey(key)) return;
      _questions[key] = (id, prompts);
      emit(
        InteractionRequested(
          nextSeq,
          QuestionRequest(
            id: key,
            title: 'Codex needs your input',
            questions: [
              for (final prompt in prompts)
                Question(
                  prompt: prompt.prompt,
                  header: prompt.header,
                  allowOther: prompt.other,
                  options: [
                    for (final option in prompt.options)
                      QuestionOption(
                        option.label,
                        description: option.description,
                      ),
                  ],
                ),
            ],
          ),
        ),
      );
      return;
    }
    // A permanent grant is not the same thing as a file-change approval.
    if ((file && params['grantRoot'] != null) ||
        (command && params['command'] is! String)) {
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
          preview: command
              ? CommandPreview(params['command'] as String)
              : switch (_fileEdits[params['itemId']]) {
                  final files? when files.isNotEmpty => TextPreview(
                    files.join('\n'),
                  ),
                  _ => null,
                },
        ),
      ),
    );
  }

  @override
  void answer(String requestId, InteractionAnswer answer) {
    final requested = _questions.remove(requestId);
    if (requested != null) {
      final rpc = _runtime?.connection.rpc;
      if (rpc != null && !rpc.isClosed) {
        rpc.reply(
          requested.$1,
          answer is QuestionAnswer && !answer.skipped
              ? codexQuestionAnswers(requested.$2, answer.picks)
              : {'answers': {}},
        );
      }
      emit(InteractionResolved(nextSeq, requestId));
      return;
    }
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
    for (final key in [..._approvals.keys, ..._questions.keys]) {
      emit(InteractionResolved(nextSeq, key));
    }
    _approvals.clear();
    _questions.clear();
    _fileEdits.clear();
    _offsets.clear();
    _diff = CodexDiffPreviewState();
    _patchItems.clear();
    _commands.clear();
    _clientTurn = null;
    _nativeTurn = null;
    _idle.reconsider();
    emit(TurnEnded(nextSeq, id, interrupted: interrupted));
  }

  @override
  void restart() {
    if (_disposed || _clientTurn != null) return;
    _reset();
    if (restored != null && _historyMessageIds.isEmpty) {
      _historyCursor = null;
      _historyCursorSeen.clear();
      _initialHistoryRead = false;
      prepare();
    }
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
    _idle.dispose();
    _reset();
    closeEvents();
  }

  @override
  Future<void> get stopped async {
    await _work;
    await _readingHistory;
    await _closing;
  }
}

final class _CodexEffort implements ModelSetting {
  _CodexEffort(this.kernel);
  final CodexDirectKernel kernel;
  @override
  List<KernelOption> optionsFor(String model) => [
    if (model == kernel._picked.id)
      for (final value in kernel._tuning?.options ?? const <String>[])
        KernelOption(
          value,
          '${value[0].toUpperCase()}${value.substring(1)}',
          Icons.bolt_rounded,
          '',
        ),
  ];
  @override
  String? get selected => kernel._effectiveEffort;
  @override
  String? selectedFor(String model) =>
      model == kernel._picked.id ? selected : null;
  @override
  void select(String model, String id) {
    if (model != kernel._picked.id ||
        kernel._tuning?.options.contains(id) != true) {
      return;
    }
    kernel._pickedEffort = id;
    kernel.emitInfoChanged();
  }

  @override
  bool get toggle => false;
}
