import 'route.dart';
import 'rpc.dart';

enum CodexHostAccount { signedOut, chatgpt, unsupported }

typedef CodexCatalogModel = ({String id, String slug, String label});
typedef CodexHostCatalog = ({
  CodexHostAccount account,
  List<CodexCatalogModel> models,
});

/// Ask only for the login kind. Do not surface or store the account's
/// email, workspace, credentials, or plan in the catalog.
Future<CodexHostAccount> readCodexHostAccount(CodexDirectRpc rpc) async {
  final response = await rpc.request('account/read', {'refreshToken': false});
  return switch (response) {
    {'account': null} => CodexHostAccount.signedOut,
    {'account': {'type': 'chatgpt'}} => CodexHostAccount.chatgpt,
    {'account': {'type': String()}} => CodexHostAccount.unsupported,
    _ => throw const CodexDirectRpcException(
      'Unrecognized Codex login status.',
    ),
  };
}

/// The model picker can show a sign-in entry for a signed-out project, but
/// only an official ChatGPT login may expose the native model catalog.
Future<CodexHostCatalog> loadCodexCatalog(
  CodexDirectRpc rpc,
  String projectCwd,
) async {
  await requireStockCodexRoute(rpc, projectCwd);
  final account = await readCodexHostAccount(rpc);
  if (account != CodexHostAccount.chatgpt)
    return (account: account, models: const <CodexCatalogModel>[]);
  final models = <CodexCatalogModel>[];
  final ids = <String>{};
  final cursors = <String>{};
  String? cursor;
  const limit = 64;
  for (var page = 0; page < 8; page++) {
    final result = await rpc.request('model/list', {
      'modelProvider': 'openai',
      'includeHidden': false,
      'limit': limit,
      if (cursor != null) 'cursor': cursor,
    });
    if (result['data'] case final List data when data.length <= limit) {
      for (final item in data) {
        if (item
            case {
              'id': final String id,
              'model': final String slug,
              'displayName': final String label,
              'hidden': false,
            }
            when id.isNotEmpty && slug.isNotEmpty && label.isNotEmpty) {
          if (!ids.add(id)) {
            throw const CodexDirectRpcException('Duplicate Codex model ID.');
          }
          models.add((id: id, slug: slug, label: label));
        }
      }
    } else {
      throw const CodexDirectRpcException('Invalid Codex model catalog.');
    }
    cursor = switch (result['nextCursor']) {
      null => null,
      final String value when value.isNotEmpty && cursors.add(value) => value,
      _ => throw const CodexDirectRpcException('Invalid Codex catalog cursor.'),
    };
    if (cursor == null)
      return (
        account: account,
        models: List<CodexCatalogModel>.unmodifiable(models),
      );
  }
  throw const CodexDirectRpcException(
    'Codex model catalog exceeded the limit.',
  );
}
