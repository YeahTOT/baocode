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
}
