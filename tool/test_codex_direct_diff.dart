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
  if (diff.length != 2 ||
      diff.first.path != 'folder/example file.txt' ||
      diff.first.added != 2 ||
      diff.first.removed != 1 ||
      diff.first.lines.first.number != 4 ||
      diff.last.kind != CodexChangeKind.created) {
    throw StateError(
      'Native diff does not preserve safe paths, hunks and counts.',
    );
  }
  if (parseCodexDiff('x' * (1 << 19)).isNotEmpty) {
    throw StateError('Unbounded diff data was parsed.');
  }
}
