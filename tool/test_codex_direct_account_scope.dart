// ignore_for_file: avoid_relative_lib_imports
import 'dart:io';

import '../lib/kernel/codex_direct/account_scope.dart';

Future<void> main() async {
  final root = await Directory.systemTemp.createTemp('codex-account-scope-');
  try {
    final guard = CodexAccountScope(root);
    final account = {'type': 'chatgpt', 'email': 'one@example.invalid'};
    final a = await guard.tag({'account': account}, 'local');
    final b = await CodexAccountScope(root).tag({'account': account}, 'local');
    final c = await guard.tag({'account': account}, 'remote');
    final d = await guard.tag({
      'account': {...account, 'workspaceName': 'Example workspace'},
    }, 'local');
    final e = await guard.tag({
      'account': {...account, 'email': 'other@example.invalid'},
    }, 'local');
    if (a == null || a != b || a == c || a == d || a == e) {
      throw StateError(
        'The profile, host, account and workspace were not bound.',
      );
    }
    if (await guard.tag({
              'account': {'type': 'apiKey'},
            }, 'local') !=
            null ||
        await guard.tag({
              'account': {'type': 'chatgpt'},
            }, 'local') !=
            null) {
      throw StateError('Unverified identity was given an ownership tag.');
    }
    final raw = await File('${root.path}/identity-salt').readAsString();
    if (raw.contains('example.invalid')) {
      throw StateError('The profile persisted an account identifier.');
    }
  } finally {
    await root.delete(recursive: true);
  }
}
