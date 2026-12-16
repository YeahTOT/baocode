// Runs on a standalone Dart SDK without Flutter package resolution.
// ignore_for_file: avoid_relative_lib_imports

// Takes a checksum-verified official Codex binary; never uses ambient login.
import 'dart:async';
import 'dart:io';

import '../lib/kernel/codex_direct/rpc.dart';
import '../lib/kernel/codex_direct/route.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1 && (args.length != 2 || args[1] != '--custom-route')) {
    throw ArgumentError(
      'Pass an absolute Codex CLI path and optionally --custom-route.',
    );
  }
  final binary = File(args.first).absolute;
  if (binary.path != args.first || !await binary.exists()) {
    throw ArgumentError('The Codex CLI path must be absolute and exist.');
  }
  final scratch = await Directory.systemTemp.createTemp('bao-codex-smoke-');
  Process? process;
  CodexDirectRpc? rpc;
  StreamSubscription<List<int>>? errors;
  try {
    final home = await Directory('${scratch.path}/home').create();
    final data = await Directory('${scratch.path}/codex').create();
    final customRoute = args.length == 2;
    if (customRoute) {
      await File('${data.path}/config.toml').writeAsString(
        'chatgpt_base_url = "https://example.invalid/backend-api/"\n',
      );
    }
    final p = process = await Process.start(
      binary.path,
      ['app-server', '--listen', 'stdio://'],
      workingDirectory: scratch.path,
      includeParentEnvironment: false,
      environment: {
        'HOME': home.path,
        'USERPROFILE': home.path,
        'CODEX_HOME': data.path,
        'PATH': Platform.environment['PATH'] ?? '',
        if (Platform.environment['SystemRoot'] case final root?)
          'SystemRoot': root,
        if (Platform.environment['TEMP'] case final temp?) 'TEMP': temp,
      },
    );
    errors = p.stderr.listen((_) {});
    final client = rpc = CodexDirectRpc(
      stdout: p.stdout,
      send: p.stdin.add,
      onEvent: (_) {},
      onServerRequest: (_) => throw StateError('Unexpected server request.'),
    );
    final info = await client.request('initialize', {
      'clientInfo': {'name': 'bao_codex_smoke', 'version': '0.1.0'},
      'capabilities': {'experimentalApi': true},
    });
    if (info['userAgent'] is! String) {
      throw StateError('Official App Server did not initialize.');
    }
    client.notify('initialized');
    try {
      await requireStockCodexRoute(client, scratch.path);
      if (customRoute) throw StateError('An overridden route was accepted.');
    } on CodexDirectRpcException catch (error) {
      if (!customRoute || !error.message.contains('stock Codex')) rethrow;
      stdout.writeln('Official App Server custom route refused before login.');
      return;
    }
    final account = await client.request('account/read', {
      'refreshToken': false,
    });
    if (!account.containsKey('account') || account['account'] != null) {
      throw StateError('Expected a fresh signed-out official runtime.');
    }
    stdout.writeln('Official App Server initialized over stdio (signed out).');
  } finally {
    rpc?.close();
    if (process != null) {
      try {
        await process.stdin.close().timeout(const Duration(seconds: 2));
        await process.exitCode.timeout(const Duration(seconds: 2));
      } on Object {
        process.kill();
        await process.exitCode.timeout(const Duration(seconds: 5));
      }
    }
    await errors?.cancel();
    await scratch.delete(recursive: true);
  }
}
