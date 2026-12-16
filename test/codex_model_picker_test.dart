import 'dart:async';

import 'package:baocode/chat/chat_screen.dart';
import 'package:baocode/chat/chat_session.dart';
import 'package:baocode/chat/composer/composer_picker.dart';
import 'package:baocode/chat/composer/session_model_picker.dart';
import 'package:baocode/kernel/agent_kernel.dart';
import 'package:baocode/kernel/codex/codex_kernel.dart';
import 'package:baocode/kernel/codex/codex_transport.dart';
import 'package:baocode/kernel/mock/mock_kernels.dart';
import 'package:baocode/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _RecordingCodex implements CodexTransport {
  final _out = StreamController<Map<String, Object?>>.broadcast(sync: true);
  final writes = <Map<String, Object?>>[];

  @override
  Stream<Map<String, Object?>> get messages => _out.stream;

  @override
  void write(Map<String, Object?> message) {
    writes.add(message);
    if (message['id'] == null) return;
    final result = switch (message['method']) {
      'initialize' => {'userAgent': 'fixture'},
      'account/read' => {
        'account': {'type': 'chatgpt'},
        'requiresOpenaiAuth': true,
      },
      'model/list' => {
        'data': [
          {'model': 'host-gpt', 'displayName': 'Project GPT'},
        ],
      },
      'thread/start' => {
        'thread': {'id': 'test-thread'},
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
      'model/list',
    ]);
  });
}
