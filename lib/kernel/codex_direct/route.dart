import 'rpc.dart';

/// Whether the project's effective configuration and active provider match
/// the stock ChatGPT route in the supported official CLI. Missing route
/// fields are not treated as the default. This does not inspect host DNS,
/// operating-system proxies, or software installed on the project host.
bool stockCodexRoute(
  Map<String, Object?> configResponse,
  Map<String, Object?> providersResponse,
) {
  if (configResponse['config'] case final Map config) {
    if (config['chatgpt_base_url'] != 'https://chatgpt.com/backend-api/' ||
        !config.containsKey('openai_base_url') ||
        config['openai_base_url'] != null ||
        (config['model_provider'] != null &&
            config['model_provider'] != 'openai')) {
      return false;
    }
  } else {
    return false;
  }
  if (providersResponse case {
    'defaultProviderId': 'openai',
    'data': final List providers,
  }) {
    final openai = providers
        .whereType<Map>()
        .where((item) => item['id'] == 'openai')
        .toList();
    if (openai.length == 1) {
      final selected = openai.single;
      if (selected['settings'] case {'type': 'openai'}) {
        return selected['canEdit'] == false &&
            selected.containsKey('baseUrl') &&
            selected['baseUrl'] == null;
      }
    }
  }
  return false;
}

/// Run before initiating sign-in or listing Codex models, and again before
/// sending input. Callers must also bind each native thread to this project
/// and verify its reported provider before using it.
Future<void> requireStockCodexRoute(CodexDirectRpc rpc, String cwd) async {
  final config = await rpc.request('config/read', {
    'cwd': cwd,
    'includeLayers': false,
  });
  final providers = await rpc.request('modelProvider/list', {'limit': 100});
  if (!stockCodexRoute(config, providers)) {
    throw const CodexDirectRpcException(
      'This project does not use the stock Codex ChatGPT provider. '
      'Nothing was sent.',
    );
  }
}
