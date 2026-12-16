import 'dart:io';

import 'package:baocode/chat/chat_session.dart';
import 'package:baocode/chat/composer/composer_picker.dart';
import 'package:baocode/chat/composer/session_model_picker.dart';
import 'package:baocode/l10n/app_localizations.dart';
import 'package:baocode/theme/app_theme.dart';
import 'package:baocode/workspace/workspace.dart';
import 'package:flutter/material.dart';
import 'package:baocode/kernel/agent_kernel.dart';
import 'package:baocode/kernel/codex_direct/kernel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:baocode/kernel/kernel_types.dart';
import 'package:baocode/models/model_provider.dart';
import 'package:baocode/models/model_providers.dart';

void main() {
  const model = (id: 'catalog-gpt', slug: 'gpt-fixture', label: 'Official GPT');

  test(
    'selecting a native model changes the draft without an Agent menu entry',
    () {
      final session = ChatSession(
        historyCount: 0,
        kernelContext: const KernelContext(cwd: '/fixture'),
      );
      addTearDown(session.dispose);
      expect(
        session.kernels.any((item) => item.id == codexDirectKernelId),
        isFalse,
      );
      expect(session.pickDirectCodexModel(model), isTrue);
      expect(session.kernel.id, codexDirectKernelId);
      expect(session.kernelChoice, isNull);
      expect(session.models?.selected.label, 'Official GPT');
    },
  );

  test('a failed Codex preflight restores the unsent draft', () async {
    final root = await Directory.systemTemp.createTemp('bao-direct-draft-');
    addTearDown(() => root.delete(recursive: true));
    final session = ChatSession(
      kernelContext: KernelContext(cwd: '${root.path}/missing-project'),
      historyCount: 0,
    );
    addTearDown(session.dispose);
    expect(session.pickDirectCodexModel(model), isTrue);
    expect(
      session.send(const ComposerMessage(text: 'Keep this draft')),
      isNotNull,
    );
    await session.stopped;
    expect(session.draft.pendingMessage?.text, 'Keep this draft');
  });

  test('the native model chooser cannot convert an existing thread', () {
    final session = ChatSession(
      kernelContext: const KernelContext(cwd: '/fixture'),
    );
    addTearDown(session.dispose);
    expect(session.pickDirectCodexModel(model), isFalse);
    expect(session.kernel.id, isNot(codexDirectKernelId));
  });

  testWidgets('Codex setup is reached from the model picker', (tester) async {
    final session = ChatSession(
      historyCount: 0,
      kernelContext: const KernelContext(cwd: '/fixture'),
    );
    addTearDown(session.dispose);
    String? project;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomLeft,
            child: SessionModelPicker(
              session: session,
              pickDirectModels: (_, path) async {
                project = path;
                return (
                  model: model,
                  tuning: (
                    options: ['medium', 'high'],
                    defaultValue: 'medium',
                    images: true,
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    expect(project, isNull);
    await tester.tap(find.byType(ComposerPicker));
    await tester.pumpAndSettle();
    expect(find.text('Codex (Preview)'), findsNothing);
    await tester.tap(find.text('Add Codex models'));
    await tester.pumpAndSettle();
    expect(project, '/fixture');
    expect(session.kernel.id, codexDirectKernelId);
    expect(find.text('Official GPT · Medium'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test('selecting Codex does not default a later independent chat to it', () {
    const project = Project('Fixture', '/fixture');
    final workspace = Workspace(projects: const [project]);
    addTearDown(workspace.dispose);
    final first = workspace.startAgent(project);
    expect(first.session.pickDirectCodexModel(model), isTrue);
    expect(workspace.preferredKernel.id, isNot(codexDirectKernelId));
    final next = workspace.startAgent(project);
    expect(next, isNot(same(first)));
    expect(next.session.kernel.id, isNot(codexDirectKernelId));
  });

  testWidgets('a saved disabled proxy model is not a second GPT choice', (
    tester,
  ) async {
    final previous = ModelProviders.current;
    final providers = ModelProviders.memory(
      providers: const [
        ModelProvider(
          id: 'old',
          name: 'Old ChatGPT',
          protocol: ProviderProtocol.codex,
        ),
        ModelProvider(
          id: 'api',
          name: 'Independent API',
          protocol: ProviderProtocol.openaiResponses,
        ),
      ],
    );
    ModelProviders.current = providers;
    addTearDown(() {
      ModelProviders.current = previous;
      providers.dispose();
    });
    late final KernelDescriptor descriptor;
    descriptor = KernelDescriptor(
      id: 'fixture',
      label: 'Fixture',
      icon: Icons.apps,
      description: '',
      create: (_) => _MenuKernel(descriptor),
    );
    final session = ChatSession(
      kernel: descriptor,
      kernels: [descriptor],
      kernelContext: const KernelContext(cwd: '/fixture'),
      historyCount: 0,
    );
    addTearDown(session.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomLeft,
            child: SessionModelPicker(session: session),
          ),
        ),
      ),
    );
    expect(find.text('Legacy ChatGPT proxy disabled'), findsOneWidget);
    await tester.tap(find.byType(ComposerPicker));
    await tester.pumpAndSettle();
    expect(find.text('Retired GPT'), findsNothing);
    expect(find.text('Independent API model'), findsOneWidget);
    expect(find.text('Add Codex models'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}

final class _MenuKernel
    with KernelEventSource
    implements AgentKernel, SelectsModel {
  _MenuKernel(this.descriptor);

  @override
  final KernelDescriptor descriptor;
  @override
  final model = LocalChoice([
    KernelOption(modelRef('old', 'gpt-old'), 'Retired GPT', Icons.code, ''),
    KernelOption(
      modelRef('api', 'gpt-api'),
      'Independent API model',
      Icons.code,
      '',
    ),
  ]);
  @override
  KernelHealth get health => KernelHealth.ready;
  @override
  String? get sessionId => null;
  @override
  Future<void> get stopped async {}
  @override
  void send(KernelTurn turn) {}
  @override
  void answer(String requestId, InteractionAnswer answer) {}
  @override
  void cancel() {}
  @override
  void restart() {}
  @override
  void prepare() {}
  @override
  void release() {}
  @override
  void dispose() => closeEvents();
}
