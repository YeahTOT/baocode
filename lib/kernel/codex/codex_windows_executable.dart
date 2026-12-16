/// Locate a native Codex executable without using CreateProcess's implicit
/// current-directory or shell search. Use only fully qualified local PATH
/// entries from the desktop user's environment.
String? resolveWindowsCodex(
  String path, {
  required bool Function(String candidate) exists,
}) {
  for (final entry in path.split(';')) {
    var directory = entry.trim();
    if (directory.length >= 2 &&
        directory.startsWith('"') &&
        directory.endsWith('"')) {
      directory = directory.substring(1, directory.length - 1);
    }
    if (!isLocalWindowsAbsolutePath(directory)) continue;
    final separator = directory.endsWith(r'\') || directory.endsWith('/')
        ? ''
        : r'\';
    final candidate = '$directory${separator}codex.exe';
    if (exists(candidate)) return candidate;
  }
  return null;
}

bool isLocalWindowsAbsolutePath(String path) =>
    RegExp(r'^[A-Za-z]:[\\/]').hasMatch(path);
