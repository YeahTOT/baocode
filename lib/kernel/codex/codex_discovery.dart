import 'codex_rpc.dart';

typedef CodexEffort = ({String id, String description});

typedef CodexModel = ({
  String id,
  String label,
  String description,
  bool isDefault,
  List<CodexEffort> efforts,
  String? defaultEffort,
});

enum CodexAccountKind { signedOut, chatgpt, apiKey, other, notRequired }

typedef CodexAccount = ({CodexAccountKind kind, String? plan});

typedef CodexLimit = ({
  bool primary,
  double usedPercent,
  int? durationMinutes,
  DateTime? reset,
});

/// Read-only capabilities of the initialized App Server on the project host.
/// No tokens, email or workspace identifiers are retained.
final class CodexDiscovery {
  const CodexDiscovery(this._rpc);
  final CodexRpc _rpc;
  static const _timeout = Duration(seconds: 8);

  /// A ChatGPT account can also authenticate a host-configured gateway.
  /// Check both the effective project config and the selected provider,
  /// without retaining or displaying config values returned by the server.
  Future<bool> usesOfficialChatGptRoute(String? cwd) async {
    final result = await _rpc.request('config/read', {
      'cwd': ?cwd,
      'includeLayers': false,
    }, timeout: _timeout);
    final config = result['config'];
    if (config is! Map ||
        (config['model_provider'] != null &&
            config['model_provider'] != 'openai') ||
        !config.containsKey('openai_base_url') ||
        config['openai_base_url'] != null ||
        config['chatgpt_base_url'] != 'https://chatgpt.com/backend-api/') {
      return false;
    }
    final listing = await _rpc.request(
      'modelProvider/list',
      const {},
      timeout: _timeout,
    );
    final rows = listing['data'];
    if (listing['defaultProviderId'] != 'openai' || rows is! List) return false;
    final openai = rows.whereType<Map>().where((row) => row['id'] == 'openai');
    if (openai.length != 1) return false;
    final provider = openai.single;
    final settings = provider['settings'];
    return provider['baseUrl'] == null &&
        settings is Map &&
        settings['type'] == 'openai';
  }

  Future<List<CodexModel>> models() async {
    final byId = <String, CodexModel>{};
    final seen = <String>{};
    String? cursor;
    for (var page = 0; page < 20; page++) {
      final result = await _rpc.request('model/list', {
        'includeHidden': false,
        'limit': 100,
        'cursor': ?cursor,
      }, timeout: _timeout);
      final rows = result['data'];
      if (rows is! List)
        throw const FormatException('Invalid Codex model list');
      for (final row in rows) {
        if (row is! Map || row['hidden'] == true) continue;
        final id = row['model'];
        if (id is! String || id.isEmpty) continue;
        final label = row['displayName'];
        final description = row['description'];
        final efforts = _efforts(row['supportedReasoningEfforts']);
        final defaultEffort = row['defaultReasoningEffort'];
        byId.putIfAbsent(
          id,
          () => (
            id: id,
            label: label is String && label.isNotEmpty ? label : id,
            description: description is String ? description : '',
            isDefault: row['isDefault'] == true,
            efforts: efforts,
            defaultEffort:
                defaultEffort is String &&
                    efforts.any((effort) => effort.id == defaultEffort)
                ? defaultEffort
                : null,
          ),
        );
      }
      final next = result['nextCursor'];
      if (next == null) return List.unmodifiable(byId.values);
      if (next is! String || next.isEmpty || !seen.add(next)) break;
      cursor = next;
    }
    throw const FormatException('Invalid Codex model pagination');
  }

  static List<CodexEffort> _efforts(Object? value) {
    if (value is! List) return const [];
    final byId = <String, CodexEffort>{};
    for (final row in value) {
      if (row is! Map) continue;
      final id = row['reasoningEffort'];
      final description = row['description'];
      if (id is! String || id.isEmpty) continue;
      byId.putIfAbsent(
        id,
        () => (id: id, description: description is String ? description : ''),
      );
    }
    return List.unmodifiable(byId.values);
  }

  Future<CodexAccount> account() async {
    final result = await _rpc.request('account/read', {
      'refreshToken': false,
    }, timeout: _timeout);
    final value = result['account'];
    if (value == null) {
      final requiresAuth = result['requiresOpenaiAuth'];
      if (requiresAuth is! bool)
        throw const FormatException('Unknown Codex account state');
      return (
        kind: requiresAuth
            ? CodexAccountKind.signedOut
            : CodexAccountKind.notRequired,
        plan: null,
      );
    }
    if (value is! Map) throw const FormatException('Invalid Codex account');
    final kind = switch (value['type']) {
      'chatgpt' => CodexAccountKind.chatgpt,
      'apiKey' => CodexAccountKind.apiKey,
      _ => CodexAccountKind.other,
    };
    final plan = value['planType'];
    return (
      kind: kind,
      plan: kind == CodexAccountKind.chatgpt && plan is String ? plan : null,
    );
  }

  Future<List<CodexLimit>> limits() async {
    final result = await _rpc.request(
      'account/rateLimits/read',
      const {},
      timeout: _timeout,
    );
    final limits = result['rateLimits'];
    if (limits is! Map)
      throw const FormatException('Invalid Codex account limits');
    return [
      for (final primary in [true, false])
        if (_limit(limits[primary ? 'primary' : 'secondary'], primary)
            case final limit?)
          limit,
    ];
  }

  static CodexLimit? _limit(Object? value, bool primary) {
    if (value is! Map) return null;
    final used = value['usedPercent'];
    if (used is! num || !used.isFinite || used < 0 || used > 100) return null;
    final duration = value['windowDurationMins'];
    final seconds = value['resetsAt'];
    return (
      primary: primary,
      usedPercent: used.toDouble(),
      durationMinutes: duration is int && duration > 0 ? duration : null,
      reset: seconds is int && seconds > 0 && seconds <= 8640000000000
          ? DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true)
          : null,
    );
  }
}
