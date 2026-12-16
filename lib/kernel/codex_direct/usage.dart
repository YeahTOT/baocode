typedef CodexRateWindow = ({String label, double fraction, DateTime? resetsAt});
typedef CodexContextSnapshot = ({int used, int window});

/// Parse the official server's current quota windows without recording
/// account IDs, credits, upsell links, or inferred billing numbers.
List<CodexRateWindow> parseCodexRateLimits(Map<String, Object?> response) {
  final limits = response['rateLimits'];
  if (limits is! Map) return [];
  final windows = <CodexRateWindow>[];
  for (final key in ['primary', 'secondary']) {
    if (limits[key] case {'usedPercent': final num percent}
        when percent.isFinite && percent >= 0 && percent <= 100) {
      final window = limits[key] as Map;
      final minutes = window['windowDurationMins'];
      final label = switch (minutes) {
        final int mins when mins > 0 && mins % 1440 == 0 => '${mins ~/ 1440}d',
        final int mins when mins > 0 && mins % 60 == 0 => '${mins ~/ 60}h',
        final int mins when mins > 0 => '${mins}m',
        _ => key == 'primary' ? 'Primary' : 'Secondary',
      };
      final reset = switch (window['resetsAt']) {
        final int seconds when seconds > 0 && seconds <= 253402300799 =>
          DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true),
        _ => null,
      };
      windows.add((label: label, fraction: percent / 100, resetsAt: reset));
    }
  }
  return windows;
}

CodexContextSnapshot? parseCodexContext(Object? tokenUsage) =>
    switch (tokenUsage) {
      {
        'modelContextWindow': final int max,
        'last': {'totalTokens': final int used},
      }
          when max > 0 && used >= 0 =>
        (used: used, window: max),
      _ => null,
    };
