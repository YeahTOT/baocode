// ignore_for_file: avoid_relative_lib_imports
import '../lib/kernel/codex_direct/diff.dart';

void main() {
  final diff = parseCodexDiff(
    '''diff --git a/folder/example file.txt b/folder/example file.txt
--- a/folder/example file.txt
+++ b/folder/example file.txt
@@ -4,2 +4,3 @@
 unchanged
-old
+new
+newer
diff --git a/../../outside b/../../outside
--- a/../../outside
+++ b/../../outside
@@ -1 +1 @@
-hidden
+hidden too
diff --git a/new.txt b/new.txt
--- /dev/null
+++ b/new.txt
@@ -0,0 +1 @@
+created
''',
  );
  if (diff.files.length != 2 ||
      diff.files.first.path != 'folder/example file.txt' ||
      diff.files.first.added != 2 ||
      diff.files.first.removed != 1 ||
      diff.files.first.lines.first.number != 4 ||
      diff.files.last.kind != CodexChangeKind.created) {
    throw StateError(
      'Native diff does not preserve safe paths, hunks and counts.',
    );
  }
  final state = CodexDiffPreviewState()
    ..replace(
      'diff --git a/ok.txt b/ok.txt\n--- a/ok.txt\n+++ b/ok.txt\n@@ -1 +1 @@\n-old\n+new\n',
    );
  if (state.current.files.single.path != 'ok.txt' || state.current.partial) {
    throw StateError('Could not display a complete initial patch.');
  }
  state.replace('x' * (1 << 19));
  if (!state.current.partial || state.current.files.single.path != 'ok.txt') {
    throw StateError('An oversized cumulative diff erased the last preview.');
  }
  state.replace('');
  if (state.current.partial || state.current.files.isNotEmpty) {
    throw StateError('A genuine empty diff could not clear the preview.');
  }
  final chinese = parseCodexDiff(
    r'''diff --git "a/\344\270\255.txt" "b/\344\270\255.txt"
--- "a/\344\270\255.txt"
+++ "b/\344\270\255.txt"
@@ -1 +1 @@
-old
+new
''',
  );
  if (chinese.partial || chinese.files.single.path != '中.txt') {
    throw StateError('A quoted Chinese filename was not decoded safely.');
  }
}
