import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../chat/chat_models.dart';
import '../agent_kernel.dart';
import '../kernel_event.dart';
import '../kernel_types.dart';
import 'codex_device_login.dart';
import 'codex_discovery.dart';
import 'codex_rpc.dart';
import 'codex_session.dart';
import 'codex_transport.dart';

/// Adapts `codex app-server` to [AgentKernel]. Codex keeps no background
/// commands and cannot put files back, so it does not declare
/// [RunsBackgroundTasks] or [RevertsChanges]: those parts of the UI are not
/// shown for it.
class CodexKernel
    with KernelEventSource
    implements
        AgentKernel,
        SelectsModel,
        SelectsEffort,
        SelectsMode,
        ProvidesCommands,
        ReportsContext,
        ReportsUsage,
        OffersDeviceSignIn,
        RewindsConversation {
  CodexKernel(
    this.descriptor,
    CodexTransport transport, {
    KernelContext context = const KernelContext(),
  }) : _launch = null,
       _cwd = null,
       _resume = null,
       _preferredModel = null,
       _settings = const {},
       _health = KernelHealth.ready {
    _bind(
      transport,
      cwd: context.cwd ?? context.resume?.cwd,
      resumeId: context.resume?.id,
    );
  }

  CodexKernel.preview(
    this.descriptor,
    KernelContext context, {
    required String cwd,
    required Future<CodexTransport> Function() start,
  }) : _launch = start,
       _cwd = cwd,
       _resume = context.resume?.id,
       _preferredModel = context.settings[KernelChoiceKind.model.name],
       _settings = context.settings,
       _health = KernelHealth.idle;

  final Future<CodexTransport> Function()? _launch;
  final String? _cwd;
  final String? _resume;
  final String? _preferredModel;
  final Map<String, String> _settings;
  final _catalog = <String, CodexModel>{};
  Future<bool>? _connecting;
  bool _needsDeviceSignIn = false;
  CodexDeviceLogin? _deviceLogin;

  void _bind(CodexTransport transport, {String? cwd, String? resumeId}) {
    final rpc = _rpc = CodexRpc(transport);
    _session = CodexSession(
      rpc,
      cwd: cwd,
      resumeId: resumeId,
      requiredModelProvider: _launch == null ? null : 'openai',
    );
    _subscription = rpc.events.listen(
      _receive,
      onDone: () => _fail('Codex App Server disconnected. Reopen the chat.'),
    );
  }

  @override
  final KernelDescriptor descriptor;
  CodexRpc? _rpc;
  CodexSession? _session;
  StreamSubscription<Map<String, Object?>>? _subscription;

  @override
  late final LocalChoice model = LocalChoice(
    _launch == null ? _models : const [],
    onChanged: (_) => emitInfoChanged(),
  );

  Future<bool> _connect() => _connecting ??= _launchAndDiscover();

  Future<bool> _launchAndDiscover() async {
    final launch = _launch;
    if (launch == null) return true;
    if (_disposed) return false;
    _health = const KernelHealth(KernelHealthStatus.starting);
    emitInfoChanged();
    try {
      final transport = await launch();
      if (_disposed) {
        // Consume buffered process output even if startup finished after
        // leaving the chat.
        CodexRpc(transport).close();
        return false;
      }
      _bind(transport, cwd: _cwd, resumeId: _resume);
      await _session!.initialize();
      final discovery = CodexDiscovery(_rpc!);
      final account = await discovery.account();
      if (_disposed || _health.status == KernelHealthStatus.failed)
        return false;
      if (account.kind == CodexAccountKind.signedOut) {
        _needsDeviceSignIn = await _officialRoute(discovery);
        if (_disposed) return false;
        _fail(
          _needsDeviceSignIn
              ? 'Sign in to Codex from this project’s model menu.'
              : _routeUnavailable,
        );
        return false;
      }
      if (account.kind != CodexAccountKind.chatgpt) {
        _fail(
          'Sign in with ChatGPT in the official Codex CLI on this project’s host, then reopen the chat.',
        );
        return false;
      }
      if (!await _officialRoute(discovery)) {
        _fail(_routeUnavailable);
        return false;
      }
      if (_disposed || _health.status == KernelHealthStatus.failed)
        return false;
      return await _loadModelChoices(discovery);
    } on Object {
      _fail(
        'Could not connect to Codex App Server on this project’s host. '
        'Check that the official Codex CLI is installed there.',
      );
      return false;
    }
  }

  Future<bool> _loadModelChoices(CodexDiscovery discovery) async {
    final models = await discovery.models();
    if (_disposed || _health.status == KernelHealthStatus.failed) return false;
    _catalog.addEntries(models.map((entry) => MapEntry(entry.id, entry)));
    model.options = [
      for (final entry in models)
        KernelOption(
          entry.id,
          entry.label,
          Icons.bolt_rounded,
          entry.description,
        ),
    ];
    final preferred = _preferredModel;
    model.reported = model.options.any((choice) => choice.id == preferred)
        ? preferred
        : models.where((entry) => entry.isDefault).firstOrNull?.id;
    _health = KernelHealth.ready;
    emitInfoChanged();
    return true;
  }

  @override
  bool get canBeginDeviceSignIn =>
      !_disposed && _needsDeviceSignIn && _deviceLogin == null && _rpc != null;

  @override
  Future<({String code, Uri url, Future<bool> confirmed})?>
  beginDeviceSignIn() async {
    if (!canBeginDeviceSignIn) return null;
    final rpc = _rpc!;
    final flow = _deviceLogin = CodexDeviceLogin(rpc);
    try {
      final discovery = CodexDiscovery(rpc);
      final account = await discovery.account();
      if (account.kind != CodexAccountKind.signedOut ||
          !await _officialRoute(discovery) ||
          _disposed ||
          _deviceLogin != flow) {
        if (_deviceLogin == flow) cancelDeviceSignIn();
        return null;
      }
      final challenge = await flow.begin();
      if (challenge == null || _disposed || _deviceLogin != flow) return null;
      return (
        code: challenge.code,
        url: challenge.url,
        confirmed: _confirmDeviceSignIn(flow, discovery),
      );
    } on Object {
      if (_deviceLogin == flow) cancelDeviceSignIn();
      return null;
    }
  }

  Future<bool> _confirmDeviceSignIn(
    CodexDeviceLogin flow,
    CodexDiscovery discovery,
  ) async {
    final accepted = await flow.completed;
    if (_disposed || _deviceLogin != flow) return false;
    if (!accepted) {
      cancelDeviceSignIn();
      return false;
    }
    return await (_connecting = _reloadAfterSignIn(flow, discovery));
  }

  Future<bool> _reloadAfterSignIn(
    CodexDeviceLogin flow,
    CodexDiscovery discovery,
  ) async {
    try {
      final account = await discovery.account();
      if (_disposed || _deviceLogin != flow) return false;
      _needsDeviceSignIn = account.kind == CodexAccountKind.signedOut;
      if (account.kind != CodexAccountKind.chatgpt ||
          !await _officialRoute(discovery) ||
          _disposed ||
          _deviceLogin != flow) {
        return false;
      }
      _health = const KernelHealth(KernelHealthStatus.starting);
      emitInfoChanged();
      return await _loadModelChoices(discovery);
    } on Object {
      _fail('Could not verify the ChatGPT sign-in on this project’s host.');
      return false;
    } finally {
      if (_deviceLogin == flow) {
        _deviceLogin = null;
        if (!_disposed) emitInfoChanged();
      }
    }
  }

  @override
  void cancelDeviceSignIn() {
    final flow = _deviceLogin;
    _deviceLogin = null;
    flow?.cancel();
    if (flow != null && !_disposed) emitInfoChanged();
  }

  @override
  late final KernelChoiceSource mode = LocalChoice(
    _modes,
    onChanged: (_) => emitInfoChanged(),
  );

  @override
  KernelHealth get health => _health;
  KernelHealth _health;

  @override
  String? get sessionId => _session?.threadId;

  @override
  Future<void> get stopped => Future.value();

  @override
  void prepare() {
    if (_launch != null) unawaited(_connect());
  }

  @override
  void release() {}

  @override
  void restart() {}

  static const _models = [
    KernelOption(
      'gpt-5.5-codex',
      'GPT-5.5 Codex',
      Icons.bolt_rounded,
      'Tuned for coding',
    ),
    KernelOption('gpt-5.5', 'GPT-5.5', Icons.bolt_rounded, 'General purpose'),
    KernelOption('gpt-5.5-mini', 'GPT-5.5 mini', Icons.bolt_rounded, 'Fastest'),
  ];

  /// Modes are its approval and sandbox policies.
  static const _modes = [
    KernelOption(
      'agent',
      'Agent',
      Icons.all_inclusive_rounded,
      'Edit the workspace, ask before commands',
    ),
    KernelOption(
      'ask',
      'Ask',
      Icons.chat_bubble_outline_rounded,
      'Read-only: answer questions',
    ),
  ];

  @override
  final List<KernelCommand> commands = const [
    KernelCommand(
      'review',
      'Review uncommitted changes',
      Icons.rate_review_outlined,
    ),
    KernelCommand(
      'compact',
      'Summarize the conversation',
      Icons.compress_rounded,
    ),
    KernelCommand(
      'init',
      'Write an AGENTS.md for this project',
      Icons.description_outlined,
    ),
    KernelCommand('diff', 'Show the git diff', Icons.difference_outlined),
    KernelCommand('new', 'Start a new chat', Icons.add_comment_outlined),
  ];

  @override
  int get contextWindow => 272000;

  String? get _threadId => sessionId;
  bool _cancelRequested = false;
  bool _interruptSent = false;
  bool _disposed = false;
  Timer? _interruptDeadline;

  /// Ours, and the server's for the same turn once it says.
  String? _turn;
  String? _serverTurn;

  /// When [_turn] began, to time it.
  DateTime? _turnStarted;
  final Set<String> _sentTurns = {};

  final Map<String, int> _textLength = {};
  final Map<String, StringBuffer> _reasoning = {};
  final Map<String, Stopwatch> _reasoningClock = {};

  /// The part of each summary streaming in.
  final Map<String, int> _reasoningPart = {};
  final Map<String, DateTime> _startedAt = {};

  /// Commands started and not completed yet, as they started.
  final Map<String, Map<String, Object?>> _commands = {};

  /// Pending approvals: our request id → the server's JSON-RPC id.
  final Map<String, Object?> _approvals = {};

  // --- Commands -------------------------------------------------------------

  @override
  void send(KernelTurn turn) {
    if (_disposed ||
        _turn != null ||
        _health.status == KernelHealthStatus.failed ||
        !_sentTurns.add(turn.id)) {
      return;
    }
    _cancelRequested = false;
    _interruptSent = false;
    _turn = turn.id;
    _turnStarted = DateTime.now();
    emit(TurnStarted(nextSeq, turn.id));
    emit(
      ItemUpserted(
        nextSeq,
        turn.id,
        UserMessageItem(
          text: turn.text,
          images: turn.images,
          sentAt: _turnStarted,
        ),
      ),
    );
    unawaited(_start(turn));
  }

  @override
  late final ModelSetting effort = _CodexEffort(this);

  List<RateLimitWindow> _limits = const [];
  DateTime? _lastUsageCheck;
  Future<void>? _usageCheck;

  @override
  List<RateLimitWindow> get accountLimits => _limits;

  @override
  String? get usageAccount => null;

  @override
  Future<void> refreshUsage({bool force = false}) {
    if (_launch == null || _disposed) return Future.value();
    if (_usageCheck case final pending?) return pending;
    if (!force && _lastUsageCheck != null) {
      final checked = _lastUsageCheck!;
      if (DateTime.now().difference(checked) < const Duration(seconds: 30)) {
        return Future.value();
      }
    }
    return _usageCheck = _readUsage().whenComplete(() => _usageCheck = null);
  }

  Future<void> _readUsage() async {
    if (!await _connect() ||
        _disposed ||
        _health.status != KernelHealthStatus.ready) {
      return;
    }
    _lastUsageCheck = DateTime.now();
    emit(
      StatsReported(
        nextSeq,
        UsageStats(limits: _limits, limitsState: LimitsState.checking),
      ),
    );
    try {
      final raw = await CodexDiscovery(_rpc!).limits();
      if (_disposed || _health.status != KernelHealthStatus.ready) return;
      _limits = List.unmodifiable(
        raw.map(
          (window) => RateLimitWindow(
            switch (window.durationMinutes) {
              final n? when n % 1440 == 0 => '${n ~/ 1440}d',
              final n? when n % 60 == 0 => '${n ~/ 60}h',
              final n? => '${n}m',
              null => window.primary ? 'Primary' : 'Secondary',
            },
            window.usedPercent / 100,
            resetsAt: window.reset,
          ),
        ),
      );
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
      if (_disposed) return;
      _limits = const [];
      emit(
        StatsReported(
          nextSeq,
          const UsageStats(limitsState: LimitsState.unavailable),
        ),
      );
    }
  }

  static const _routeUnavailable =
      'Codex is not using the verified official ChatGPT route on this project’s '
      'host. Check the CLI provider and endpoint settings. Nothing was sent.';

  Future<bool> _officialRoute(CodexDiscovery discovery) async {
    try {
      return await discovery.usesOfficialChatGptRoute(_cwd);
    } on Object {
      // Older servers or incomplete responses cannot establish the route.
      return false;
    }
  }

  Future<void> _start(KernelTurn turn) async {
    try {
      if (_launch != null && !await _connect()) return;
      if (_disposed || _turn != turn.id) return;
      if (_cancelRequested) {
        _endTurn(turn.id, interrupted: true);
        return;
      }
      final session = _session!;
      await session.openThread(model.selected);
      if (_disposed || _turn != turn.id) return;
      if (_launch != null) {
        final discovery = CodexDiscovery(_rpc!);
        final account = await discovery.account();
        if (account.kind != CodexAccountKind.chatgpt ||
            !await _officialRoute(discovery)) {
          _fail(_routeUnavailable);
          return;
        }
      }
      if (_disposed || _turn != turn.id) return;
      if (_cancelRequested) {
        _endTurn(turn.id, interrupted: true);
        return;
      }
      emitInfoChanged();
      final readOnly = mode.selected == 'ask';
      final serverTurn = await session.startTurn({
        'input': [
          {'type': 'text', 'text': turn.text},
          for (final note in turn.notes) {'type': 'text', 'text': note},
        ],
        if (model.selected case final selected?) 'model': selected,
        if (effort.selected case final level?) 'effort': level,
        'approvalPolicy': readOnly ? 'never' : 'on-request',
        'sandboxPolicy': {'type': readOnly ? 'readOnly' : 'workspaceWrite'},
      });
      if (_disposed || _turn != turn.id) return;
      if (_serverTurn != null && _serverTurn != serverTurn) {
        _fail('Codex reported an unexpected turn. Reopen the chat.');
        return;
      }
      _serverTurn = serverTurn;
      if (_cancelRequested) unawaited(_interrupt());
    } on CodexRouteMismatch {
      _fail(_routeUnavailable);
    } on Object {
      if (_disposed || _health.status == KernelHealthStatus.failed) return;
      _fail(
        _session?.turnOutcomeUnknown == true
            ? 'Codex did not confirm the turn. Reopen the chat to check '
                  'its state before sending again.'
            : 'Could not open the Codex thread. Reopen the chat.',
      );
    }
  }

  Future<void> _interrupt() async {
    final serverTurn = _serverTurn;
    final threadId = _threadId;
    final ours = _turn;
    if (serverTurn == null ||
        threadId == null ||
        ours == null ||
        _interruptSent) {
      return;
    }
    _interruptSent = true;
    try {
      await _rpc!.request('turn/interrupt', {
        'threadId': threadId,
        'turnId': serverTurn,
      });
      if (_turn != ours || _disposed) return;
      _interruptDeadline = Timer(const Duration(seconds: 10), () {
        if (_turn == ours) {
          _fail('Codex did not confirm the stop. Reopen the chat to check.');
        }
      });
    } on Object {
      if (_turn == ours && !_disposed) {
        _fail('Codex did not confirm the stop. Reopen the chat to check.');
      }
    }
  }

  void _fail(String message) {
    if (_disposed || _health.status == KernelHealthStatus.failed) return;
    _health = KernelHealth(KernelHealthStatus.failed, message: message);
    emitInfoChanged();
    if (_turn case final turn?) {
      emit(
        ItemUpserted(
          nextSeq,
          'error:$turn',
          NoticeItem(NoticeKind.error, message),
        ),
      );
      _endTurn(turn, interrupted: true);
    }
  }

  @override
  void answer(String requestId, InteractionAnswer answer) {
    if (_cancelRequested || _turn == null) return;
    final rpcId = _approvals.remove(requestId);
    if (rpcId == null) return;
    final decision = switch (answer) {
      ApprovalAnswer(decision: ApprovalDecision.allowOnce) => 'accept',
      ApprovalAnswer(decision: ApprovalDecision.allowAlways) =>
        'acceptForSession',
      _ => 'decline',
    };
    try {
      _rpc!.answer(rpcId, {'decision': decision});
      emit(InteractionResolved(nextSeq, requestId));
    } on Object {
      emit(InteractionResolved(nextSeq, requestId));
      _fail('Codex did not accept the approval response. Reopen the chat.');
    }
  }

  @override
  void cancel() {
    if (_turn == null) return;
    _cancelRequested = true;
    unawaited(_interrupt());
  }

  @override
  Future<bool> rewind({
    required String itemId,
    required int index,
    required int turns,
    String? lastSeen,
  }) async {
    if (_turn != null || _disposed || _session?.turnOutcomeUnknown == true)
      return false;
    if (_threadId case final threadId? when turns > 0) {
      try {
        await _rpc!.request('thread/rollback', {
          'threadId': threadId,
          'numTurns': turns,
        });
      } on Object {
        return false;
      }
    }
    if (_disposed) return false;
    emit(Rewound(nextSeq, itemId: itemId, index: index));
    return true;
  }

  @override
  void dispose() {
    _disposed = true;
    cancelDeviceSignIn();
    _interruptDeadline?.cancel();
    unawaited(_subscription?.cancel());
    _session?.close();
    closeEvents();
  }

  // --- Translation ------------------------------------------------------------

  void _receive(Map<String, Object?> message) {
    if (_disposed || _turn == null || _threadId == null) return;
    final method = message['method'] as String?;
    final params = (message['params'] as Map?)?.cast<String, Object?>();
    if (method == null) return;
    final eventThread = params?['threadId'];
    if (eventThread != null && eventThread != _threadId) return;
    final eventTurn = params?['turnId'];
    if (eventTurn != null && _serverTurn != null && eventTurn != _serverTurn) {
      return;
    }
    if (message.containsKey('id')) {
      _serverRequest(message['id'], method, params ?? const {});
      return;
    }
    switch (method) {
      case 'turn/started':
        final active = (params!['turn'] as Map)['id'] as String;
        if (_serverTurn != null && _serverTurn != active) return;
        _serverTurn = active;
        if (_cancelRequested) unawaited(_interrupt());
      case 'turn/completed':
        final turn = params!['turn'] as Map;
        if (turn['id'] != _serverTurn) return;
        if (_turn case final ours?) {
          final status = turn['status'];
          if (status != 'completed' && status != 'interrupted') {
            emit(
              ItemUpserted(
                nextSeq,
                'error:$ours',
                const NoticeItem(NoticeKind.error, 'The Codex turn failed.'),
              ),
            );
          }
          _endTurn(ours, interrupted: status != 'completed');
        }
      case 'item/started':
        _itemStarted((params!['item'] as Map).cast<String, Object?>());
      case 'item/completed':
        _itemCompleted((params!['item'] as Map).cast<String, Object?>());
      case 'item/reasoning/summaryTextDelta':
        final id = params!['itemId'] as String;
        final buffer = _reasoning[id];
        if (buffer == null) return;
        // Each part of the summary (its own bold title and text) apart from
        // the one before.
        final part = params['summaryIndex'] as int?;
        final separate =
            part != null && buffer.isNotEmpty && part != _reasoningPart[id];
        if (part != null) _reasoningPart[id] = part;
        final delta = '${separate ? '\n\n' : ''}${params['delta'] as String}';
        final offset = buffer.length;
        buffer.write(delta);
        emit(TextDelta(nextSeq, id, offset, delta, tokens: buffer.length));
      case 'item/agentMessage/delta':
        final id = params!['itemId'] as String;
        final offset = _textLength[id];
        if (offset == null) return;
        final delta = params['delta'] as String;
        _textLength[id] = offset + delta.length;
        emit(TextDelta(nextSeq, id, offset, delta));
      case 'thread/tokenUsage/updated':
        final usage = params!['tokenUsage'] as Map;
        emit(
          UsageReported(
            nextSeq,
            ContextUsage(
              window: usage['modelContextWindow'] as int? ?? contextWindow,
              // The last request's, which is what the context holds; the
              // total adds up every request, and never drops on compacting.
              used: (usage['last'] as Map)['totalTokens'] as int,
            ),
          ),
        );
    }
  }

  void _serverRequest(
    Object? rpcId,
    String method,
    Map<String, Object?> params,
  ) {
    final (title, preview) = switch (method) {
      'item/commandExecution/requestApproval' => (
        'Run command',
        CommandPreview('${params['command']}') as ApprovalPreview?,
      ),
      'item/fileChange/requestApproval' => ('Apply changes', null),
      _ => (null, null),
    };
    if (title == null || rpcId == null) return;
    final id = 'approval:$rpcId';
    _approvals[id] = rpcId;
    emit(
      InteractionRequested(
        nextSeq,
        ApprovalRequest(
          id: id,
          title: title,
          toolName: method.split('/')[1],
          reason: params['reason'] as String?,
          preview: preview,
          alwaysAllowLabel: 'Approve for this session',
        ),
      ),
    );
  }

  void _itemStarted(Map<String, Object?> item) {
    final id = item['id'] as String;
    switch (item['type']) {
      case 'reasoning':
        _reasoning[id] = StringBuffer();
        _reasoningClock[id] = Stopwatch()..start();
        emit(
          ItemUpserted(
            nextSeq,
            id,
            ThinkingItem(text: '', tokens: 0, startedAt: DateTime.now()),
            streaming: true,
          ),
        );
      case 'agentMessage':
        _textLength[id] = 0;
        emit(
          ItemUpserted(
            nextSeq,
            id,
            const AssistantTextItem(''),
            streaming: true,
          ),
        );
      case 'commandExecution':
        _startedAt[id] = DateTime.now();
        _commands[id] = item;
        emit(ItemUpserted(nextSeq, id, _commandItem(item)));
    }
  }

  void _itemCompleted(Map<String, Object?> item) {
    final id = item['id'] as String;
    switch (item['type']) {
      case 'reasoning':
        final buffer = _reasoning.remove(id);
        final clock = _reasoningClock.remove(id)?..stop();
        _reasoningPart.remove(id);
        final text =
            buffer?.toString() ??
            (item['summary'] as List<Object?>? ?? const []).join('\n\n');
        emit(
          ItemCompleted(
            nextSeq,
            id,
            item: ThinkingItem(
              text: text,
              tokens: text.length,
              seconds: math.max(
                1,
                ((clock?.elapsedMilliseconds ?? 0) / 1000).round(),
              ),
            ),
          ),
        );
      case 'agentMessage':
        _textLength.remove(id);
        emit(
          ItemCompleted(
            nextSeq,
            id,
            item: AssistantTextItem(item['text'] as String, at: DateTime.now()),
          ),
        );
      case 'commandExecution':
        emit(ItemUpserted(nextSeq, id, _commandItem(item)));
        _startedAt.remove(id);
        _commands.remove(id);
      case 'fileChange':
        final changes = item['changes'] as List<Object?>;
        for (final (index, raw) in changes.indexed) {
          final change = raw as Map;
          _fileChange(
            '$id:$index',
            change['path'] as String,
            change['diff'] as String,
            kind: (change['kind'] as Map?)?['type'] as String?,
          );
        }
    }
  }

  /// A command as the history shows it: reads and searches as tool rows,
  /// anything else as a terminal.
  ChatItem _commandItem(Map<String, Object?> item) {
    final actions = [
      for (final action in item['commandActions'] as List<Object?>? ?? const [])
        (action as Map).cast<String, Object?>(),
    ];
    final output = item['aggregatedOutput'] as String?;
    final done = item['status'] == 'completed' || item['status'] == 'failed';
    if (actions.isNotEmpty && actions.every((a) => a['type'] == 'read')) {
      final path = actions.first['path'] as String;
      return ToolCallItem(
        kind: ToolKind.read,
        target: path.split(RegExp(r'[/\\]')).last,
        path: path,
      );
    }
    if (actions.isNotEmpty && actions.every((a) => a['type'] == 'search')) {
      final matches = [
        for (final line in (output ?? '').split('\n'))
          if (line.isNotEmpty) line.split(':').take(2).join(':'),
      ];
      return ToolCallItem(
        kind: ToolKind.grep,
        target: actions.first['query'] as String,
        detail: done ? '${matches.length} results' : null,
        results: matches,
      );
    }
    return TerminalItem(
      command: item['command'] as String,
      output: output ?? '',
      status: !done
          ? CommandStatus.running
          : item['exitCode'] == 0
          ? CommandStatus.succeeded
          : CommandStatus.failed,
      startedAt: _startedAt[item['id']],
    );
  }

  /// A unified diff as a diff card and a pending change. A file added or
  /// deleted ([kind]) has its whole text for a diff.
  void _fileChange(String id, String path, String diff, {String? kind}) {
    final lines = <DiffLine>[];
    var added = 0;
    var removed = 0;
    var oldLine = 1;
    var newLine = 1;
    final hunk = RegExp(r'^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@');
    for (final line in diff.split('\n')) {
      if (hunk.firstMatch(line) case final match?) {
        oldLine = int.parse(match.group(1)!);
        newLine = int.parse(match.group(2)!);
        continue;
      }
      if (line.isEmpty) continue;
      final text = line.substring(1);
      switch (line[0]) {
        case '+':
          lines.add(DiffLine(DiffLineType.added, newLine++, text));
          added++;
        case '-':
          lines.add(DiffLine(DiffLineType.removed, oldLine++, text));
          removed++;
        default:
          lines.add(DiffLine(DiffLineType.context, newLine++, text));
          oldLine++;
      }
    }
    final slash = path.lastIndexOf(RegExp(r'[/\\]'));
    emit(
      ItemUpserted(
        nextSeq,
        id,
        CodeDiffItem(
          fileName: path.substring(slash + 1),
          directory: slash < 0 ? '' : path.substring(0, slash),
          lines: lines,
        ),
      ),
    );
    emit(
      FileEdited(
        nextSeq,
        FileChange(path: path, added: added, removed: removed),
        original: switch (kind) {
          'add' => const OriginalText(null),
          'delete' => OriginalText(diff),
          _ => OriginalByPatch(diff),
        },
      ),
    );
  }

  void _endTurn(String turn, {required bool interrupted}) {
    _turn = null;
    _serverTurn = null;
    _interruptDeadline?.cancel();
    _interruptDeadline = null;
    for (final id in [..._reasoning.keys]) {
      _itemCompleted({'type': 'reasoning', 'id': id});
    }
    for (final id in [..._textLength.keys]) {
      _textLength.remove(id);
      emit(ItemCompleted(nextSeq, id));
    }
    // A command stopped with its turn: it will not report its end.
    for (final item in [..._commands.values]) {
      _itemCompleted({...item, 'status': 'failed'});
    }
    for (final id in _approvals.keys) {
      emit(InteractionResolved(nextSeq, id));
    }
    _approvals.clear();
    emit(
      TurnEnded(
        nextSeq,
        turn,
        interrupted: interrupted,
        worked: switch (_turnStarted) {
          final started? => DateTime.now().difference(started),
          null => null,
        },
        finishedAt: DateTime.now(),
      ),
    );
  }
}

final class _CodexEffort implements ModelSetting {
  _CodexEffort(this._kernel);

  final CodexKernel _kernel;
  final _chosen = <String, String>{};

  @override
  bool get toggle => false;

  @override
  List<KernelOption> optionsFor(String model) => [
    for (final entry
        in _kernel._catalog[model]?.efforts ?? const <CodexEffort>[])
      KernelOption(
        entry.id,
        entry.id[0].toUpperCase() + entry.id.substring(1),
        Icons.bolt_rounded,
        entry.description,
      ),
  ];

  @override
  String? get selected => switch (_kernel.model.selected) {
    final model? => selectedFor(model),
    null => null,
  };

  @override
  String? selectedFor(String model) {
    final entry = _kernel._catalog[model];
    if (entry == null) return null;
    final requested =
        _chosen[model] ??
        _kernel._settings[modelSettingKey(KernelChoiceKind.effort, model)];
    return entry.efforts.any((item) => item.id == requested)
        ? requested
        : entry.defaultEffort;
  }

  @override
  void select(String model, String id) {
    if (!_kernel._catalog.containsKey(model) ||
        !optionsFor(model).any((item) => item.id == id))
      return;
    _chosen[model] = id;
    _kernel.model.select(model);
    _kernel.emitInfoChanged();
  }
}
