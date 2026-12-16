// Runs on a standalone Dart SDK without Flutter package resolution.
// ignore_for_file: avoid_relative_lib_imports

import '../lib/kernel/codex_direct/route.dart';

void main() {
  final config = <String, Object?>{
    'chatgpt_base_url': 'https://chatgpt.com/backend-api/',
    'openai_base_url': null,
    'model_provider': null,
  };
  final provider = <String, Object?>{
    'id': 'openai',
    'canEdit': false,
    'baseUrl': null,
    'settings': {'type': 'openai'},
  };
  final list = {
    'defaultProviderId': 'openai',
    'data': [provider],
  };
  check(stockCodexRoute({'config': config}, list), 'stock route accepted');
  check(
    !stockCodexRoute({
      'config': {...config}..remove('openai_base_url'),
    }, list),
    'unknown OpenAI route is not treated as default',
  );
  for (final entry in {
    'model_provider': 'local-gateway',
    'chatgpt_base_url': 'https://chatgpt.com.example.invalid/backend-api/',
    'openai_base_url': 'https://gateway.example.invalid/v1',
  }.entries) {
    check(
      !stockCodexRoute({
        'config': {...config, entry.key: entry.value},
      }, list),
      'custom settings rejected: ${entry.key}',
    );
  }
  check(
    !stockCodexRoute(
      {'config': config},
      {...list, 'defaultProviderId': 'relay'},
    ),
    'nondefault provider rejected',
  );
  check(
    !stockCodexRoute(
      {'config': config},
      {
        ...list,
        'data': [provider, provider],
      },
    ),
    'ambiguous provider rejected',
  );
  check(
    !stockCodexRoute(
      {'config': config},
      {
        ...list,
        'data': [
          {...provider}..remove('baseUrl'),
        ],
      },
    ),
    'missing provider base is not treated as default',
  );
  check(
    !stockCodexRoute(
      {'config': config},
      {
        ...list,
        'data': [
          {
            ...provider,
            'settings': {'type': 'custom'},
          },
        ],
      },
    ),
    'overridden built-in rejected',
  );
}

void check(bool ok, String message) {
  if (!ok) throw StateError(message);
}
