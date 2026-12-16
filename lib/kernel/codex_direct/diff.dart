enum CodexChangeKind { created, modified, deleted }

enum CodexDiffKind { context, added, removed }

typedef CodexDiffLine = ({CodexDiffKind kind, int number, String text});
typedef CodexFilePatch = ({
  String path,
  CodexChangeKind kind,
  int added,
  int removed,
  List<CodexDiffLine> lines,
});

final _hunk = RegExp(r'^@@ -[0-9]+(?:,[0-9]+)? \+([0-9]+)(?:,[0-9]+)? @@');

/// Read-only preview of the official unified turn diff. Unsafe, quoted or
/// absolute paths are not converted to actionable review entries.
List<CodexFilePatch> parseCodexDiff(String raw) {
  if (raw.length > (1 << 18)) return [];
  final result = <CodexFilePatch>[];
  final lines = <CodexDiffLine>[];
  String? before;
  String? after;
  int? number;
  var added = 0;
  var removed = 0;
  var sealed = false;
  void finish() {
    final left = before;
    final right = after;
    final path = right == '/dev/null' ? left : right;
    if (path != null && path != '/dev/null' && result.length < 64) {
      result.add((
        path: path,
        kind: right == '/dev/null'
            ? CodexChangeKind.deleted
            : left == '/dev/null'
            ? CodexChangeKind.created
            : CodexChangeKind.modified,
        added: added,
        removed: removed,
        lines: List<CodexDiffLine>.unmodifiable(lines),
      ));
    }
    lines.clear();
    before = null;
    after = null;
    number = null;
    added = 0;
    removed = 0;
    sealed = false;
  }

  for (final line in raw.split('\n')) {
    if (line.startsWith('diff --git ')) {
      finish();
      continue;
    }
    if (!sealed) {
      if (line.startsWith('--- ')) {
        before = _path(line.substring(4), 'a/');
      } else if (line.startsWith('+++ ')) {
        after = _path(line.substring(4), 'b/');
      }
    }
    if (_hunk.firstMatch(line) case final match?) {
      number = int.tryParse(match.group(1)!);
      sealed = true;
      continue;
    }
    final current = number;
    if (current == null || line.isEmpty) continue;
    final kind = switch (line[0]) {
      ' ' => CodexDiffKind.context,
      '+' => CodexDiffKind.added,
      '-' => CodexDiffKind.removed,
      _ => null,
    };
    if (kind == null) continue;
    if (kind == CodexDiffKind.added) added++;
    if (kind == CodexDiffKind.removed) {
      removed++;
    } else {
      number = current + 1;
    }
    if (lines.length < 400) {
      lines.add((kind: kind, number: current, text: line.substring(1)));
    }
  }
  finish();
  return result;
}

String? _path(String header, String prefix) {
  if (header == '/dev/null') return header;
  if (!header.startsWith(prefix)) return null;
  final path = header.substring(prefix.length);
  if (path.isEmpty ||
      path.length > 1024 ||
      RegExp(r'[\x00-\x1f\\:\x22]').hasMatch(path) ||
      path
          .split('/')
          .any(
            (segment) => segment.isEmpty || segment == '.' || segment == '..',
          )) {
    return null;
  }
  return path;
}
