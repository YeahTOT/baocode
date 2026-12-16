// Runs with an isolated Dart package configuration for crypto.
// ignore_for_file: avoid_relative_lib_imports

import 'dart:io';

import '../lib/kernel/codex_direct/executable.dart';

Future<void> main() async {
  final sandbox = await Directory.systemTemp.createTemp('bao-codex-exe-');
  try {
    final project = await Directory('${sandbox.path}/project').create();
    final tools = await Directory('${sandbox.path}/tools').create();
    final projectBinary = await File('${project.path}/codex')
        .writeAsString('abc');
    final installedBinary = await File('${tools.path}/codex')
        .writeAsString('abc');
    final digest =
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad';
    final allowed = await verifiedCodexExecutable(
      candidate: installedBinary.path,
      projectCwd: project.path,
      sha256Digest: digest,
    );
    if (allowed != await installedBinary.resolveSymbolicLinks()) {
      throw StateError('Verified executable was not resolved.');
    }
    for (final (path, expectedDigest) in [
      (projectBinary.path, digest),
      (installedBinary.path, '0' * 64),
      ('codex', digest),
    ]) {
      try {
        await verifiedCodexExecutable(
          candidate: path,
          projectCwd: project.path,
          sha256Digest: expectedDigest,
        );
        throw StateError('Untrusted executable accepted.');
      } on Exception {
        // Expected. StateError is an Error, not an Exception.
      }
    }
    if (!Platform.isWindows) {
      final symlink = await Link('${tools.path}/other')
          .create(projectBinary.path);
      try {
        await verifiedCodexExecutable(
          candidate: symlink.path,
          projectCwd: project.path,
          sha256Digest: digest,
        );
        throw StateError('Symlink into project accepted.');
      } on Exception {
        // Expected.
      }
    }
  } finally {
    await sandbox.delete(recursive: true);
  }
}
