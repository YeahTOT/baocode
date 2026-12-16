import 'rpc.dart';

typedef CodexHistoryMessage = ({
  String id,
  String turnId,
  bool user,
  String text,
});
typedef CodexHistoryPage = ({
  List<CodexHistoryMessage> messages,
  String? nextCursor,
});

/// Read a bounded page of display text from a single BaoCode-owned
/// native thread. Callers must bind and verify an existing owned thread
/// before requesting pages; never use this to enumerate all CLI chats.
Future<CodexHistoryPage> readCodexTextHistory(
  CodexDirectRpc rpc,
  String threadId, {
  String? cursor,
}) async {
  const limit = 32;
  final response = await rpc.request('thread/items/list', {
    'threadId': threadId,
    'cursor': ?cursor,
    'limit': limit,
    'sortDirection': 'desc',
    'deferOutput': true,
  });
  final Object? data = response['data'];
  if (data is! List || data.length > limit) {
    throw const CodexDirectRpcException('Invalid Codex history page.');
  }
  final next = switch (response['nextCursor']) {
    null => null,
    final String value when value.isNotEmpty && value != cursor => value,
    _ => throw const CodexDirectRpcException('Invalid Codex history cursor.'),
  };
  final messages = <CodexHistoryMessage>[];
  final seen = <String>{};
  for (final row in data.reversed) {
    if (row case {'turnId': final String turnId, 'item': final Map item}) {
      final id = item['id'];
      if (id is! String || id.isEmpty || !seen.add(id)) continue;
      switch (item) {
        case {'type': 'userMessage', 'content': final List content}:
          final text = [
            for (final entry in content)
              if (entry case {'type': 'text', 'text': final String text}) text,
          ].join('\n');
          final imageCount = content
              .whereType<Map>()
              .where(
                (input) =>
                    input['type'] == 'image' || input['type'] == 'localImage',
              )
              .length;
          if (text.isNotEmpty || imageCount > 0) {
            final visible = [
              if (text.isNotEmpty) text,
              if (imageCount > 0)
                '[${imageCount == 1 ? '1 image' : '$imageCount images'}]',
            ].join('\n');
            messages.add((id: id, turnId: turnId, user: true, text: visible));
          }
        case {'type': 'agentMessage', 'text': final String text}:
          messages.add((id: id, turnId: turnId, user: false, text: text));
      }
    }
  }
  return (
    messages: List<CodexHistoryMessage>.unmodifiable(messages),
    nextCursor: next,
  );
}
