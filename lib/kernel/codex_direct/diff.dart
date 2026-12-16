import 'dart:convert';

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

typedef CodexDiffSnapshot = ({List<CodexFilePatch> files, bool partial});

/// App Server sends cumulative snapshots. An oversized or undecodable
/// snapshot is not a report that the previous edits disappeared.
final class CodexDiffPreviewState {
  CodexDiffSnapshot current = (files: const <CodexFilePatch>[], partial: false);

  void replace(String raw) {
    final next = parseCodexDiff(raw);
    current = next.partial && next.files.isEmpty
        ? (files: current.files, partial: true)
        : next;
  }
}

final _hunk = RegExp(r'^@@ -[0-9]+(?:,[0-9]+)? \+([0-9]+)(?:,[0-9]+)? @@');

/// Read-only preview of the official unified turn diff. Unsafe, quoted or
/// absolute paths are not converted to actionable review entries.
CodexDiffSnapshot parseCodexDiff(String raw) {
  if (raw.length > (1 << 18)) {
    return (files: const <CodexFilePatch>[], partial: true);
  }
  var partial = false;
  final result = <CodexFilePatch>[];
  final lines = <CodexDiffLine>[];
  String? before;
  String? after;
  int? number;
  var added = 0;
  var removed = 0;
  var sealed = false;
  var sawFile = false;
  void finish() {
    final left = before;
    final right = after;
    final path = right == '/dev/null' ? left : right;
    if (sawFile && (left == null || right == null || result.length >= 64)) {
      partial = true;
    }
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
    sawFile = false;
  }

  for (final line in raw.split('\n')) {
    if (line.startsWith('diff --git ')) {
      finish();
      sawFile = true;
      continue;
    }
    if (!sealed) {
      if (line.startsWith('--- ')) {
        sawFile = true;
        before = _path(line.substring(4), 'a/');
        if (before == null) partial = true;
      } else if (line.startsWith('+++ ')) {
        after = _path(line.substring(4), 'b/');
        if (after == null) partial = true;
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
    } else {
      partial = true;
    }
  }
  finish();
  return (files: List<CodexFilePatch>.unmodifiable(result), partial: partial);
}

String? _path(String header, String prefix) {
  final name = _unquote(header);
  if (name == '/dev/null') return name;
  if (name == null || !name.startsWith(prefix)) return null;
  final path = name.substring(prefix.length);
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

// Git quotes non-ASCII filenames using octal UTF-8 bytes. Decode before
// enforcing the same safe project-relative path rules used for plain names.
String? _unquote(String header) {
  if (!header.startsWith('"')) return header;
  if (!header.endsWith('"') || header.length < 2) return null;
  final value = header.substring(1, header.length - 1);
  final bytes = <int>[];
  var segment = 0;
  for (var index = 0; index < value.length; index++) {
    if (value.codeUnitAt(index) != 92) continue;
    bytes.addAll(utf8.encode(value.substring(segment, index)));
    if (++index >= value.length) return null;
    final code = value.codeUnitAt(index);
    if (code == 34 || code == 92) {
      bytes.add(code);
    } else {
      if (index + 2 >= value.length) return null;
      final octal = value.substring(index, index + 3);
      if (!RegExp(r'^[0-7]{3}$').hasMatch(octal)) return null;
      final decoded = int.parse(octal, radix: 8);
      if (decoded > 255) return null;
      bytes.add(decoded);
      index += 2;
    }
    segment = index + 1;
  }
  bytes.addAll(utf8.encode(value.substring(segment)));
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return null;
  }
}
