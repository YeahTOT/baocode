// Runs on a standalone Dart SDK without Flutter package resolution.
// ignore_for_file: avoid_relative_lib_imports

import 'dart:io';

import '../lib/kernel/codex_direct/owned_threads.dart';

Future<void> main() async {
  final scratch = await Directory.systemTemp.createTemp('bao-codex-index-');
  try {
    final first = CodexOwnedThreads(scratch);
    final record = CodexOwnedThread(
      id: 'native-1',
      project: 'ssh://host-one/home/fixture',
      accountTag: 'a' * 64,
      model: (id: 'catalog', slug: 'wire', label: 'GPT'),
      updatedAt: DateTime.utc(2026),
    );
    await first.keep(record);
    final restarted = CodexOwnedThreads(scratch);
    final loaded = await restarted.locate(record.id, record.project);
    if (loaded?.model != record.model ||
        loaded?.accountTag != record.accountTag) {
      throw StateError('Owned thread could not be restored.');
    }
    if (await restarted.locate(record.id, 'ssh://host-two/home/fixture') !=
        null) {
      throw StateError('Another SSH host could restore a thread.');
    }
    if (await restarted.locate('../outside', record.project) != null) {
      throw StateError('Unsafe identifier accepted.');
    }
    try {
      await restarted.keep(
        CodexOwnedThread(
          id: record.id,
          project: record.project,
          accountTag: 'b' * 64,
          model: record.model,
          updatedAt: record.updatedAt,
        ),
      );
      throw StateError('Thread provenance was reassigned.');
    } on Exception {
      // Expected.
    }
    final entries = await restarted.list();
    if (entries.length != 1 || entries.single.accountTag != record.accountTag) {
      throw StateError('Index contains the wrong metadata.');
    }
  } finally {
    await scratch.delete(recursive: true);
  }
}
