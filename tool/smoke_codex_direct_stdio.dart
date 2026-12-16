// Runs on a standalone Dart SDK without Flutter package resolution.
// ignore_for_file: avoid_relative_lib_imports

// Takes a checksum-verified official Codex binary; never uses ambient login.
import 'dart:io';

import '../lib/kernel/codex_direct/rpc.dart';
import '../lib/kernel/codex_direct/catalog.dart';
import '../lib/kernel/codex_direct/connection.dart';
import '../lib/kernel/codex_direct/local_host.dart';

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
  CodexHostConnection? connection;
  try {
    final home = await Directory('${scratch.path}/home').create();
    final data = await Directory('${scratch.path}/codex').create();
    final customRoute = args.length == 2;
    if (customRoute) {
      await File('${data.path}/config.toml').writeAsString(
        'chatgpt_base_url = "https://example.invalid/backend-api/"\n',
      );
    }
    final host = connection = await launchLocalCodexHost(
      binary: binary.path,
      cwd: scratch.path,
      onEvent: (_) {},
      onServerRequest: (_) => throw StateError('Unexpected server request.'),
      environment: {
        'HOME': home.path,
        'USERPROFILE': home.path,
        'CODEX_HOME': data.path,
        'PATH': Platform.environment['PATH'] ?? '',
        'SystemRoot': ?Platform.environment['SystemRoot'],
        'TEMP': ?Platform.environment['TEMP'],
      },
    );
    try {
      final catalog = await loadCodexCatalog(host.rpc, scratch.path);
      if (catalog.account != CodexHostAccount.signedOut ||
          catalog.models.isNotEmpty) {
        throw StateError('Expected a fresh signed-out official runtime.');
      }
      if (customRoute) throw StateError('An overridden route was accepted.');
    } on CodexDirectRpcException catch (error) {
      if (!customRoute || !error.message.contains('stock Codex')) rethrow;
      stdout.writeln('Official App Server custom route refused before login.');
      return;
    }
    stdout.writeln('Official App Server initialized over stdio (signed out).');
  } finally {
    await connection?.close();
    await _deleteScratch(scratch);
  }
}

// Windows can keep a short-lived filesystem handle after the process exits.
Future<void> _deleteScratch(Directory directory) async {
  for (var attempt = 0; ; attempt++) {
    try {
      await directory.delete(recursive: true);
      return;
    } on FileSystemException catch (error) {
      if (!Platform.isWindows ||
          error.osError?.errorCode != 32 ||
          attempt >= 19) {
        rethrow;
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }
}
