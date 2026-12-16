import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../remote/remote_location.dart';
import '../../remote/ssh_host.dart';
import 'account_scope.dart';
import 'catalog.dart';
import 'connection.dart';
import 'device_login.dart';
import 'local_host.dart';
import 'rpc.dart';
import 'session.dart';
import 'ssh_host.dart';

typedef CodexWireHandler = void Function(Map<String, Object?>);

/// One selected workspace project and one official native process.
final class CodexProjectRuntime {
  CodexProjectRuntime._(
    this.location,
    this.cwd,
    this.connection,
    this.login,
    this._hostScope,
  );

  final String location;
  final String cwd;
  final String _hostScope;
  final CodexHostConnection connection;
  final CodexDeviceLogin login;

  Future<CodexHostCatalog> loadModels() =>
      loadCodexCatalog(connection.rpc, cwd);

  Future<String?> accountTag(CodexAccountScope scope) async => scope.tag(
    await connection.rpc.request('account/read', {'refreshToken': false}),
    _hostScope,
  );

  Future<CodexDirectSession> bind(
    CodexCatalogModel model, {
    String? resumeId,
    Future<void> Function()? verifyIdentity,
  }) => CodexDirectSession.open(
    rpc: connection.rpc,
    cwd: cwd,
    model: model.slug,
    resumeId: resumeId,
    verifyIdentity: verifyIdentity,
    samePath: RemoteLocation.pathsOf(location).equals,
  );

  Future<void> close() => connection.close();

  /// Start only when the user invokes the model picker or opens a kept
  /// native conversation. Never boot SSH projects merely to populate
  /// workspace-wide preferences.
  static Future<CodexProjectRuntime> open(
    String location, {
    required CodexWireHandler onEvent,
    required CodexWireHandler onServerRequest,
  }) async {
    if (location.trim().isEmpty) {
      throw const CodexDirectRpcException(
        'Open a project to use official Codex.',
      );
    }
    CodexDeviceLogin? login;
    void dispatch(Map<String, Object?> event) {
      login?.observe(event);
      onEvent(event);
    }

    final hostName = RemoteLocation.hostOf(location);
    final CodexHostConnection connection;
    final String cwd;
    final String hostScope;
    if (hostName != null) {
      if (hostName.isEmpty || RemoteLocation.isWsl(hostName)) {
        throw const CodexDirectRpcException(
          'Select a Linux SSH project for Codex.',
        );
      }
      final host = SshHosts.instance[hostName];
      final client = await host.ready;
      final home = host.home;
      if (client.hello?.platform.os != 'linux' ||
          home == null ||
          !p.posix.isAbsolute(home)) {
        throw const CodexDirectRpcException(
          'This is not a supported Linux SSH host.',
        );
      }
      cwd = RemoteLocation.pathOf(location);
      if (p.posix.equals(cwd, home) || p.posix.isWithin(cwd, home)) {
        throw const CodexDirectRpcException(
          'Open a project folder narrower than the SSH home directory to use Codex.',
        );
      }

      final saved = SshHosts.instance.savedServers()[hostName];
      hostScope = jsonEncode([
        'ssh',
        hostName,
        saved?.address,
        saved?.jump,
        home,
      ]);
      connection = await launchSshCodexHost(
        location: location,
        binary: p.posix.join(home, '.local', 'bin', 'codex'),
        onEvent: dispatch,
        onServerRequest: onServerRequest,
      );
    } else {
      try {
        cwd = await Directory(location).resolveSymbolicLinks();
      } on FileSystemException {
        throw const CodexDirectRpcException(
          'The Codex project folder is unavailable.',
        );
      }
      hostScope = 'local';
      final binary = await _packagedLocalBinary();
      connection = await launchLocalCodexHost(
        binary: binary,
        cwd: cwd,
        onEvent: dispatch,
        onServerRequest: onServerRequest,
      );
    }
    final device = login = CodexDeviceLogin(connection.rpc, cwd);
    return CodexProjectRuntime._(location, cwd, connection, device, hostScope);
  }

  static Future<String> _packagedLocalBinary() async {
    final name = switch ((Platform.isWindows, Platform.isLinux)) {
      (true, _) => 'codex-x86_64-pc-windows-msvc.exe',
      (_, true) => 'codex-x86_64-unknown-linux-musl',
      _ => throw const CodexDirectRpcException('Unsupported local Codex host.'),
    };
    final bundled = p.join(
      p.dirname(Platform.resolvedExecutable),
      'codex',
      name,
    );
    if (!await File(bundled).exists()) {
      throw const CodexDirectRpcException(
        'The verified Codex companion is missing from this BaoCode installation.',
      );
    }
    return bundled;
  }
}
