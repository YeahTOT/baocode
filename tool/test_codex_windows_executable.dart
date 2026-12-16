import '../lib/kernel/codex/codex_windows_executable.dart';
import 'test_codex_rpc.dart' show check;

void main() {
  final probes = <String>[];
  final resolved = resolveWindowsCodex(
    r'.;;tools;C:relative;\not-absolute;"C:\Program Files\Codex";D:\bin;\\share\bin',
    exists: (candidate) {
      probes.add(candidate);
      return candidate == r'D:\bin\codex.exe';
    },
  );
  check(
    resolved == r'D:\bin\codex.exe',
    'Did not resolve a native PATH executable',
  );
  check(
    probes.join('|') == r'C:\Program Files\Codex\codex.exe|D:\bin\codex.exe',
    'Probed an untrusted relative, network or shell executable',
  );
  check(
    resolveWindowsCodex('', exists: (_) => true) == null,
    'Empty PATH must not search the worktree',
  );
}
