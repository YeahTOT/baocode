// ignore_for_file: avoid_relative_lib_imports
import 'dart:io';

import '../lib/kernel/codex_direct/ssh_install_plan.dart';

Future<void> main() async {
  if (!Platform.isLinux) return;
  final directory = await Directory.systemTemp.createTemp('bao-install-unit-');
  final outside = await Directory.systemTemp.createTemp('bao-install-outside-');
  try {
    final root = Directory(
      '${directory.path}/.baocode-server/codex-direct/0.177.3',
    );
    final existing = File('${root.path}/codex');
    await root.create(recursive: true);
    await existing.writeAsString('abc');
    Future<ProcessResult> run(String checksum) => Process.run('/bin/sh', [
      '-c',
      codexSshInstallScript,
      'test-install',
      directory.path,
      'https://example.invalid/never-request-this',
      'unused',
      checksum,
    ]);
    if ((await run(
          'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
        )).exitCode !=
        0) {
      throw StateError('Existing verified companion did not bypass download.');
    }
    if ((await run('0' * 64)).exitCode != 23 ||
        await existing.readAsString() != 'abc') {
      throw StateError('Existing companion was replaced or not checked.');
    }
    await Directory('${directory.path}/.baocode-server')
        .delete(recursive: true);
    await Link('${directory.path}/.baocode-server').create(outside.path);
    if ((await run('0' * 64)).exitCode != 21 || !await outside.list().isEmpty) {
      throw StateError('Installer followed a link out of its user home.');
    }
  } finally {
    await directory.delete(recursive: true);
    await outside.delete(recursive: true);
  }
}
