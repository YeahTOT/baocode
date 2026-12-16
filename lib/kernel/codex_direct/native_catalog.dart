import 'dart:io';

import 'package:path/path.dart' as p;

import '../../platform/data_dir.dart';
import '../../remote/remote_location.dart';
import '../agent_kernel.dart';
import 'account_scope.dart';
import 'owned_threads.dart';
import 'project_runtime.dart';
import 'route.dart';
import 'rpc.dart';

/// Native history shown by BaoCode comes only from its own index.
final class CodexThreadRecord extends SessionRecord {
  CodexThreadRecord(this.owned)
    : super(
        id: owned.id,
        cwd: owned.project,
        updatedAt: owned.updatedAt,
        title: '',
      );

  final CodexOwnedThread owned;
}

final class CodexHistoryProfile {
  CodexHistoryProfile._(Directory directory)
    : threads = CodexOwnedThreads(directory),
      accounts = CodexAccountScope(directory);

  static final _profiles = <String, CodexHistoryProfile>{};
  static CodexHistoryProfile get current {
    final path = p.join(DataDirectory.current.stateDir, 'codex-native');
    return _profiles.putIfAbsent(
      path,
      () => CodexHistoryProfile._(Directory(path)),
    );
  }

  final CodexOwnedThreads threads;
  final CodexAccountScope accounts;
}

final class NativeCodexCatalog implements SessionCatalog, DeletesSessionIn {
  const NativeCodexCatalog();

  @override
  Future<List<ProjectRecord>> projects() async {
    final owned = await CodexHistoryProfile.current.threads.list();
    final grouped = <String, List<SessionRecord>>{};
    for (final entry in owned) {
      (grouped[entry.project] ??= []).add(CodexThreadRecord(entry));
    }
    return [
      for (final entry in grouped.entries)
        ProjectRecord(path: entry.key, sessions: entry.value),
    ];
  }

  @override
  Future<List<SessionRecord>> sessionsIn(String cwd) async => [
    for (final entry in await CodexHistoryProfile.current.threads.list())
      if (entry.project == cwd) CodexThreadRecord(entry),
  ];

  @override
  Future<void> delete(String id) async {
    final records = await CodexHistoryProfile.current.threads.list();
    if (records.where((record) => record.id == id).firstOrNull
        case final record?) {
      await deleteIn(id, record.project);
    }
  }

  @override
  Future<void> deleteIn(String id, String cwd) async {
    final store = CodexHistoryProfile.current.threads;
    final owned = await store.locate(id, cwd);
    if (owned == null) return;
    final runtime = await CodexProjectRuntime.open(
      cwd,
      onEvent: (_) {},
      onServerRequest: (_) {},
    );
    try {
      final rpc = runtime.connection.rpc;
      await requireStockCodexRoute(rpc, runtime.cwd);
      if (await runtime.accountTag(CodexHistoryProfile.current.accounts) !=
          owned.accountTag) {
        throw const CodexDirectRpcException(
          'Only the original project account can delete this native thread.',
        );
      }
      final result = await rpc.request('thread/read', {
        'threadId': id,
        'includeTurns': false,
      });
      if (result
          case {
            'thread': {
              'id': final String actualId,
              'modelProvider': 'openai',
              'cwd': final String actualCwd,
            },
          }
          when actualId == id &&
              RemoteLocation.pathsOf(cwd).equals(runtime.cwd, actualCwd)) {
        if (await runtime.accountTag(CodexHistoryProfile.current.accounts) !=
            owned.accountTag) {
          throw const CodexDirectRpcException(
            'The project login changed before deletion.',
          );
        }
      } else {
        throw const CodexDirectRpcException(
          'The native thread does not belong to this project.',
        );
      }
      await rpc.request('thread/delete', {'threadId': id});
      await store.forget(owned);
    } finally {
      await runtime.close();
    }
  }
}
