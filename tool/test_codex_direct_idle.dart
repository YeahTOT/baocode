// ignore_for_file: avoid_relative_lib_imports
import '../lib/kernel/codex_direct/idle_release.dart';

Future<void> main() async {
  var busy = true;
  var releases = 0;
  final idle = CodexIdleRelease(
    canRelease: () => !busy,
    release: () => releases++,
    grace: const Duration(milliseconds: 18),
  );
  idle.hide();
  await Future<void>.delayed(const Duration(milliseconds: 40));
  if (releases != 0) throw StateError('The native runtime was active.');
  busy = false;
  idle.reconsider();
  idle.show();
  await Future<void>.delayed(const Duration(milliseconds: 40));
  if (releases != 0) throw StateError('The conversation was visible again.');
  idle.hide();
  await Future<void>.delayed(const Duration(milliseconds: 40));
  if (releases != 1) {
    throw StateError('The idle native process was not released.');
  }
  idle.dispose();
}
