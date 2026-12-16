import 'dart:io';

import 'package:baocode/chat/chat_session.dart';
import 'package:baocode/kernel/agent_kernel.dart';
import 'package:baocode/kernel/codex_direct/kernel.dart';
import 'package:baocode/kernel/codex_direct/native_catalog.dart';
import 'package:baocode/kernel/codex_direct/owned_threads.dart';
import 'package:baocode/kernel/kernel_registry.dart';
import 'package:baocode/platform/data_dir.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'owned native history is listed without starting any remote processes',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'bao-codex-sidebar-',
      );
      final old = DataDirectory.current;
      DataDirectory.current = DataDirectory(directory.path);
      addTearDown(() async {
        DataDirectory.current = old;
        await directory.delete(recursive: true);
      });
      const project = 'ssh://fixture-host/home/codex-project';
      final item = CodexOwnedThread(
        id: 'native-fixture',
        project: project,
        accountTag: 'a' * 64,
        model: (id: 'native-model', slug: 'native-model', label: 'Native GPT'),
        updatedAt: DateTime.utc(2026),
      );
      await CodexHistoryProfile.current.threads.keep(item);
      final projects = await const NativeCodexCatalog().projects();
      expect(projects.single.path, project);
      expect(projects.single.sessions.single.id, item.id);
      expect(
        await const NativeCodexCatalog().sessionsIn('/unrelated-project'),
        isEmpty,
      );
      final session = ChatSession(
        kernel: nativeCodexHistoryDescriptor,
        kernelContext: KernelContext(
          cwd: project,
          resume: projects.single.sessions.single,
        ),
        historyCount: 0,
      );
      addTearDown(session.dispose);
      expect(session.kernelChoice, isNull);
      expect(session.canSend, isFalse);
      expect(session.sessionId, item.id);
      expect(
        KernelRegistry.all.any((k) => k.id == codexDirectKernelId),
        isFalse,
      );
    },
  );
}
