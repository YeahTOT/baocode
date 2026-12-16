// ignore_for_file: avoid_relative_lib_imports
import '../lib/kernel/codex_direct/usage.dart';

void main() {
  final limits = parseCodexRateLimits(<String, Object?>{
    'accountId': 'not-for-display',
    'rateLimits': {
      'primary': {
        'usedPercent': 41,
        'windowDurationMins': 300,
        'resetsAt': 1797422400,
      },
      'secondary': {'usedPercent': 105, 'windowDurationMins': 10080},
    },
  });
  if (limits.length != 1 ||
      limits.single.fraction != .41 ||
      limits.single.label != '5h' ||
      limits.single.resetsAt?.isUtc != true) {
    throw StateError('Rate windows not shown from the official snapshot.');
  }
  final context = parseCodexContext({
    'modelContextWindow': 200000,
    'last': {'totalTokens': 41000},
    'total': {'totalTokens': 999999},
  });
  if (context?.used != 41000 || context?.window != 200000) {
    throw StateError('The cumulative token count was used as current context.');
  }
  if (parseCodexContext({
        'last': {'totalTokens': 7},
      }) !=
      null) {
    throw StateError('Estimated an unknown context size.');
  }
}
