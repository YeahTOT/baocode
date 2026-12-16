import 'dart:async';

import 'package:baocode/chat/chat_screen.dart';
import 'package:baocode/chat/chat_session.dart';
import 'package:baocode/chat/composer/composer_picker.dart';
import 'package:baocode/chat/composer/session_model_picker.dart';
import 'package:baocode/kernel/agent_kernel.dart';
import 'package:baocode/kernel/codex/codex_kernel.dart';
import 'package:baocode/kernel/codex/codex_transport.dart';
import 'package:baocode/kernel/mock/mock_kernels.dart';
import 'package:baocode/kernel/kernel_types.dart';
import 'package:baocode/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _RecordingCodex implements CodexTransport {
  final _out = StreamController<Map<String, Object?>>.broadcast(sync: true);
  final writes = <Map<String, Object?>>[];
  String? endpoint;
  String threadProvider = 'openai';
  String? accountType = 'chatgpt';

  void finishDeviceSignIn() {
    accountType = 'chatgpt';
    _out.add({
      'method': 'account/login/completed',
      'params': {'loginId': 'fixture-login', 'success': true},
    });
  }

  @override
  Stream<Map<String, Object?>> get messages => _out.stream;

  @override
  void write(Map<String, Object?> message) {
    writes.add(message);
    if (message['id'] == null) return;
    final result = switch (message['method']) {
      'initialize' => {'userAgent': 'fixture'},
      'account/read' => {
        'account': accountType == null ? null : {'type': accountType},
        'requiresOpenaiAuth': true,
      },
      'account/login/start' => {
        'type': 'chatgptDeviceCode',
        'loginId': 'fixture-login',
        'userCode': 'CODE-12345',
        'verificationUrl': 'https://auth.openai.com/codex/device',
      },
      'account/login/cancel' => {'status': 'canceled'},
      'config/read' => {
        'config': {
          'model_provider': null,
          'openai_base_url': endpoint,
          'chatgpt_base_url': 'https://chatgpt.com/backend-api/',
        },
      },
      'modelProvider/list' => {
        'defaultProviderId': 'openai',
        'data': [
          {
            'id': 'openai',
            'settings': {'type': 'openai'},
          },
        ],
      },
      'model/list' => {
        'data': [
          {'model': 'host-gpt', 'displayName': 'Project GPT'},
        ],
      },
      'thread/start' => {
        'thread': {'id': 'test-thread', 'modelProvider': threadProvider},
      },
      'turn/start' => {
        'turn': {'id': 'test-turn'},
      },
      _ => throw StateError('Unexpected request: ${message['method']}'),
    };
    _out.add({'id': message['id'], 'result': result});
  }

  @override
  void close() => unawaited(_out.close());
}

void main() {
  const project = KernelContext(cwd: '/example/project');
  late KernelDescriptor codex;
  late _RecordingCodex server;
  late int launches;

  ChatSession session() => ChatSession(
    kernels: [MockKernels.claudeCode, codex],
    historyCount: 0,
    kernelContext: project,
  );

  setUp(() {
    launches = 0;
    server = _RecordingCodex();
    codex = KernelDescriptor(
      id: 'codex',
      label: 'Codex',
      icon: Icons.bolt_rounded,
      description: '',
      discoverInModelPicker: true,
      create: (context) {
        expect(context, same(project));
        return CodexKernel.preview(
          codex,
          context,
          cwd: project.cwd!,
          start: () async {
            launches++;
            return server;
          },
        );
      },
    );
  });

  test(
    'routes a draft and its first turn to the selected Codex model',
    () async {
      final chat = session();
      addTearDown(chat.dispose);
      chat.draft.save('草稿', const TextSelection.collapsed(offset: 2), []);
      expect(launches, 0);
      chat.discoverPickerModels();
      chat.discoverPickerModels();
      await pumpEventQueue();
      expect(launches, 1);
      final menu = chat.pickerModels!;
      final gpt = menu.options.singleWhere((o) => o.label == 'Project GPT');
      menu.onSelected(gpt);
      expect(chat.kernel, same(codex));
      expect(chat.draft.content, '草稿');
      expect(chat.models!.selected.id, 'host-gpt');
      expect(server.writes.map((m) => m['method']), [
        'initialize',
        'initialized',
        'account/read',
        'config/read',
        'modelProvider/list',
        'model/list',
      ]);
      chat.send(const ComposerMessage(text: 'hello'));
      await pumpEventQueue();
      expect(chat.kernelLocked, isTrue);
      final sent = server.writes.singleWhere(
        (m) => m['method'] == 'turn/start',
      );
      expect((sent['params'] as Map)['model'], 'host-gpt');
      expect(chat.pickerModels!.options, chat.models!.options);
    },
  );

  test(
    'preview blocks the host endpoint override before listing models',
    () async {
      server.endpoint = 'http://127.0.0.1:1';
      final live = codex.create(project);
      addTearDown(live.dispose);
      live.send(const KernelTurn(id: 'blocked', text: 'Do not forward'));
      await pumpEventQueue();
      expect(live.health.message, contains('Nothing was sent'));
      expect(server.writes.map((m) => m['method']), [
        'initialize',
        'initialized',
        'account/read',
        'config/read',
      ]);
    },
  );

  test(
    'a GPT-looking choice cannot send a turn on a different thread provider',
    () async {
      server.threadProvider = 'fixture-custom';
      final live = codex.create(project);
      addTearDown(live.dispose);
      live.send(const KernelTurn(id: 'blocked', text: 'Do not forward'));
      await pumpEventQueue();
      expect(live.health.message, contains('Nothing was sent'));
      expect(server.writes.last['method'], 'thread/start');
      expect(live.sessionId, isNull);
    },
  );

  testWidgets('selects GPT from the actual composer without touching Agent', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final chat = session();
    addTearDown(chat.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: ChatScreen(session: chat),
      ),
    );
    await tester.pump();
    final modelMenu = find.descendant(
      of: find.byType(SessionModelPicker),
      matching: find.byType(ComposerPicker),
    );
    expect(launches, 0);
    expect(modelMenu, findsOneWidget);
    await tester.tap(modelMenu);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final gpt = find.text('Project GPT').hitTestable();
    expect(gpt, findsOneWidget);
    await tester.tap(gpt);
    await tester.pump();
    expect(chat.kernel, same(codex));
    expect(chat.models!.selected.id, 'host-gpt');
    expect(server.writes.map((m) => m['method']), [
      'initialize',
      'initialized',
      'account/read',
      'config/read',
      'modelProvider/list',
      'model/list',
    ]);
  });

  testWidgets(
    'the signed-out device flow starts only from the model menu action',
    (tester) async {
      server.accountType = null;
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final chat = session();
      addTearDown(chat.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: ChatScreen(session: chat),
        ),
      );
      await tester.pump();
      final modelMenu = find.descendant(
        of: find.byType(SessionModelPicker),
        matching: find.byType(ComposerPicker),
      );
      await tester.tap(modelMenu);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        server.writes.where((m) => m['method'] == 'account/login/start'),
        isEmpty,
      );
      final action = find.text('Codex · Sign In').hitTestable();
      expect(action, findsOneWidget);
      await tester.tap(action);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('CODE-12345'), findsOneWidget);
      expect(
        server.writes.where((m) => m['method'] == 'account/login/start'),
        hasLength(1),
      );
      expect(
        server.writes.where((m) => m['method'] == 'thread/start'),
        isEmpty,
      );
      server.finishDeviceSignIn();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('CODE-12345'), findsNothing);
      await tester.tap(modelMenu);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Project GPT').hitTestable(), findsOneWidget);
      expect(launches, 1);
    },
  );
}
