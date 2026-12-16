import 'package:flutter/material.dart';

import 'dart:io';

import 'agent_kernel.dart';
import 'claude_code/claude_code_kernel.dart';
import 'codex/codex_kernel.dart';
import '../remote/remote_claude.dart';
import '../remote/remote_codex.dart';
import '../remote/remote_location.dart';

/// The kernels the user can pick from. Another kernel is an adapter and a
/// line here.
abstract final class KernelRegistry {
  static final KernelDescriptor claudeCode = KernelDescriptor(
    id: 'claude-code',
    label: 'Claude Code',
    icon: Icons.auto_awesome_rounded,
    description: 'Anthropic’s coding agent',
    create: (context) => ClaudeCodeKernel(
      claudeCode,
      context,
      // On the project's host: this machine, or a remote one's.
      start: startClaude,
      readHistory: readClaudeHistory,
      readHistoryPage: readClaudeHistoryPage,
      readHistoryUntil: (session, {required turns, before, required until}) =>
          readClaudeHistoryPage(
            session,
            turns: turns,
            before: before,
            until: until,
          ),
      searchEarlierHistory: searchClaudeEarlierHistory,
      readGoal: readClaudeGoal,
      forkSession: forkClaudeSession,
      usageOffBy: () => claudeUsageOffByAt(context.cwd),
      rejectTooOld: rejectTooOldClaude,
    ),
    catalog: const ClaudeCatalog(),
  );

  static final KernelDescriptor codex = KernelDescriptor(
    id: 'codex',
    label: 'Codex (Preview)',
    icon: Icons.data_object_rounded,
    description: 'Official Codex App Server on the project’s host',
    discoverInModelPicker: true,
    create: (context) {
      final location =
          context.cwd ?? context.resume?.cwd ?? Directory.current.path;
      return CodexKernel.preview(
        codex,
        context,
        cwd: RemoteLocation.pathOf(location),
        start: () => startProjectCodex(location),
      );
    },
  );

  /// The app's compiled-in choices, before a test overrides the registry.
  static final defaultKernels = List<KernelDescriptor>.unmodifiable([
    claudeCode,
    if (const bool.fromEnvironment('BAOCODE_CODEX_PREVIEW')) codex,
  ]);

  static List<KernelDescriptor> _all = defaultKernels;

  static List<KernelDescriptor> get all => _all;

  /// Replaces the kernels on offer, e.g. with mock ones under test.
  static void use(List<KernelDescriptor> kernels) => _all = kernels;
}
