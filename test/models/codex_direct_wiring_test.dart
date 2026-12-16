import 'package:flutter_test/flutter_test.dart';

import 'package:baocode/models/codex/codex_service.dart';
import 'package:baocode/models/model_provider.dart';
import 'package:baocode/models/model_runtime.dart';

void main() {
  const provider = ModelProvider(
    id: 'old-chatgpt',
    name: 'Old ChatGPT',
    protocol: ProviderProtocol.codex,
  );

  test('saved ChatGPT provider cannot query models through the old route', () {
    expect(
      listUpstreamModels(provider, 'unused'),
      throwsA(
        isA<UpstreamException>().having(
          (error) => error.toString(),
          'reason',
          contains(legacyChatGptRouteDisabled),
        ),
      ),
    );
  });

  test(
    'the desktop refuses its legacy OAuth login before opening a browser',
    () {
      expect(
        codexService.login(provider.id),
        throwsA(
          isA<CodexException>().having(
            (error) => error.message,
            'reason',
            legacyChatGptRouteDisabled,
          ),
        ),
      );
    },
  );
}
