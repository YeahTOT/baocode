import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// Creates a profile-local pseudonym for the ChatGPT login reported by the
/// official App Server. The index never stores the address, workspace name
/// or raw credentials. A missing or changed identity fails closed on resume.
final class CodexAccountScope {
  CodexAccountScope(this.profile);
  final Directory profile;
  Future<List<int>>? _key;

  Future<String?> tag(Map<String, Object?> response, String hostScope) async {
    if (response['account']
        case {'type': 'chatgpt', 'email': final String address}
        when address.trim().isNotEmpty &&
            address.length <= 320 &&
            hostScope.isNotEmpty) {
      final account = response['account'] as Map;
      final workspace = account['workspaceName'];
      if (workspace != null &&
          (workspace is! String || workspace.length > 500)) {
        return null;
      }
      final message = utf8.encode(
        jsonEncode([
          'baocode-native-codex-v1',
          hostScope,
          address.trim().toLowerCase(),
          workspace,
        ]),
      );
      final key = await (_key ??= _loadKey());
      return Hmac(sha256, key).convert(message).toString();
    }
    return null;
  }

  Future<List<int>> _loadKey() async {
    await profile.create(recursive: true);
    final file = File('${profile.path}${Platform.pathSeparator}identity-salt');
    if (!await file.exists()) {
      try {
        await file.create(exclusive: true);
        final random = Random.secure();
        final key = List<int>.generate(32, (_) => random.nextInt(256));
        await file.writeAsString(base64UrlEncode(key), flush: true);
        return key;
      } on PathExistsException {
        // Another window is creating the same profile's key.
      }
    }
    for (var attempts = 0; attempts < 8; attempts++) {
      if (await file.length() == 44) {
        final key = base64Url.decode(await file.readAsString());
        if (key.length == 32) return key;
      }
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
    throw const FormatException('Cannot read the local Codex identity key.');
  }
}
