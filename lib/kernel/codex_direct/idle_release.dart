import 'dart:async';

/// A hidden, idle conversation need not keep a native App Server resident.
/// Never discard a running turn or a process that cannot safely be reopened.
final class CodexIdleRelease {
  CodexIdleRelease({
    required this.canRelease,
    required this.release,
    this.grace = const Duration(seconds: 15),
  });

  final bool Function() canRelease;
  final void Function() release;
  final Duration grace;
  Timer? _timer;
  bool _hidden = false;
  bool _disposed = false;

  void show() {
    _hidden = false;
    _cancel();
  }

  void hide() {
    _hidden = true;
    reconsider();
  }

  void reconsider() {
    _cancel();
    if (_disposed || !_hidden || !canRelease()) return;
    _timer = Timer(grace, () {
      _timer = null;
      if (!_disposed && _hidden && canRelease()) release();
    });
  }

  void dispose() {
    _disposed = true;
    _cancel();
  }

  void _cancel() {
    _timer?.cancel();
    _timer = null;
  }
}
