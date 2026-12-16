import 'dart:async';

import 'package:flutter/material.dart';

import '../../channel/channel_setup.dart' show ChannelSetup;
import '../../kernel/agent_kernel.dart';
import '../../kernel/codex_direct/catalog.dart';
import '../../kernel/kernel_types.dart';
import '../../l10n/l10n.dart';
import '../../models/model_provider.dart'
    show ProviderProtocol, builtinProviderId, parseModelRef;
import '../../models/model_providers.dart';
import '../../models/model_runtime.dart' show codexService;
import '../../models/model_welcome.dart';
import '../../settings/settings_dialog.dart'
    show SettingsOpener, SettingsSection;
import '../../theme/app_theme.dart';
import '../../theme/codicons.dart';
import '../../theme/theme_optical_widgets.dart';
import '../chat_session.dart';
import '../resume_after_reset.dart';
import '../widgets/hover_builder.dart';
import 'composer_picker.dart';
import 'codex_model_dialog.dart';

/// The pill that picks [session]'s model, each model's settings (its
/// effort, its context) beside it: the composer's, and the one a plan is
/// started with. With no model to run on, one that sets a model up
/// ([showModelWelcome]); nothing where the kernel picks no model.
class SessionModelPicker extends StatelessWidget {
  const SessionModelPicker({
    super.key,
    required this.session,
    this.pickerKey,
    this.tooltip,
    this.tapRegionGroupId,
    this.focusNode,
    this.pickDirectModels = showDirectCodexModels,
  });

  final ChatSession session;

  /// The picker's own, to open it from a keybinding.
  final GlobalKey<ComposerPickerState>? pickerKey;

  /// See [ComposerPicker.tooltip], [ComposerPicker.tapRegionGroupId] and
  /// [ComposerPicker.focusNode].
  final String? tooltip;
  final Object? tapRegionGroupId;
  final FocusNode? focusNode;
  final Future<CodexModelSelection?> Function(BuildContext, String)
  pickDirectModels;

  /// The model with its settings, e.g. "Opus · 1M · High": the context
  /// only when it is not the standard one; its upstream before it only
  /// when another upstream has a model of its name. The one answering in
  /// its place ([fallback]) in its stead.
  String _label(
    KernelOption model,
    List<KernelOption> options, {
    String? fallback,
  }) => [
    if (fallback == null)
      if (model.group case final group?
          when options.any(
            (other) =>
                other.label == model.label && other.group?.id != group.id,
          ))
        group.label,
    fallback ?? model.label,
    for (final setting in session.modelSettings(model.id))
      if (setting.selected case final selected?
          when setting.kind != KernelChoiceKind.context ||
              selected != setting.options.first)
        selected.label,
  ].join(' · ');

  /// Beside a model of the account's plan, last: whether an agent stopped
  /// at its usage limit goes on by itself once it resets. Not where it
  /// cannot be set.
  ModelSettingChoice? _resumeAfterLimit(BuildContext context, String model) {
    final write = ResumeAfterResetSetting.write;
    if (write == null || !session.continuesAfterLimit(model)) return null;
    final on = KernelOption(
      'on',
      context.l10n.resumeAfterLimitToggle,
      Icons.schedule_send_rounded,
      '',
    );
    final enabled = ResumeAfterResetSetting.current();
    return ModelSettingChoice(
      kind: null,
      options: [on],
      selected: enabled ? on : null,
      toggle: true,
      onSelected: (_) => write(!enabled),
    );
  }

  /// Beside a model of ChatGPT accounts, last: whether an account out of
  /// quota uses up a reset credit of its own by itself.
  ModelSettingChoice? _autoResetCredits(BuildContext context, String model) {
    final providers = ModelProviders.current;
    final provider = providers.provider(parseModelRef(model)?.provider);
    // Reset credits are ChatGPT's.
    if (provider == null || provider.protocol != ProviderProtocol.codex) {
      return null;
    }
    final on = KernelOption(
      'on',
      context.l10n.autoResetCreditsToggle,
      Icons.restart_alt_rounded,
      '',
    );
    final enabled = provider.autoResetCredits;
    return ModelSettingChoice(
      kind: null,
      options: [on],
      selected: enabled ? on : null,
      toggle: true,
      onSelected: (_) => unawaited(() async {
        final now = providers.provider(provider.id) ?? provider;
        await providers.save(now.copyWith(autoResetCredits: !enabled));
        // Turned on: one out of quota already uses its credit now.
        if (!enabled) {
          await codexService.refreshUsage(
            providers.provider(provider.id) ?? now,
          );
        }
      }()),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    // Its switches turned, as settings.json says.
    listenable: Listenable.merge([
      session,
      ?ResumeAfterResetSetting.changes,
      ModelProviders.current,
    ]),
    builder: (context, _) => _build(context),
  );

  Future<void> _pickDirectCodex(BuildContext context) async {
    final project = session.kernelContext.cwd;
    if (!session.canPickDirectCodex || project == null) return;
    final picked = await pickDirectModels(context, project);
    if (picked != null &&
        session.draft.images.isNotEmpty &&
        picked.tuning?.images != true &&
        context.mounted) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          content: Text(
            Localizations.localeOf(context).languageCode == 'zh'
                ? '这个 Codex 模型不支持图片。请选其他模型，或先移除草稿里的图片。'
                : 'This Codex model does not accept images. Pick another model or remove the draft images.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }

    if (picked != null) {
      session.pickDirectCodexModel(picked.model, tuning: picked.tuning);
    }
  }

  Widget _build(BuildContext context) {
    final model = session.models;
    final l10n = context.l10n;
    final codexLabel = Localizations.localeOf(context).languageCode == 'zh'
        ? '添加 Codex 模型'
        : 'Add Codex models';
    final codex = session.canPickDirectCodex
        ? KernelOption('codex-direct-add', codexLabel, Icons.code_rounded, '')
        : null;
    if (model == null && codex != null) {
      final other = KernelOption(
        'other-model-setup',
        l10n.modelSetUp,
        Icons.tune_rounded,
        '',
      );
      return ComposerPicker(
        key: pickerKey,
        options: [codex, other],
        selected: other,
        label: l10n.modelSetUp,
        onSelected: (option) => option == codex
            ? unawaited(_pickDirectCodex(context))
            : unawaited(showModelWelcome(context)),
      );
    }
    if (model == null) {
      if (!session.health.noModel) return const SizedBox.shrink();
      return _SetUpPill(
        label: l10n.modelSetUp,
        onTap: () => unawaited(showModelWelcome(context)),
      );
    }
    bool isLegacyProxy(KernelOption option) =>
        ModelProviders.current
            .provider(parseModelRef(option.id)?.provider)
            ?.protocol ==
        ProviderProtocol.codex;
    final legacy = isLegacyProxy(model.selected);
    final disabledLabel = Localizations.localeOf(context).languageCode == 'zh'
        ? '旧版 ChatGPT 反代已停用'
        : 'Legacy ChatGPT proxy disabled';
    final options = [
      for (final option in model.options)
        if (!isLegacyProxy(option)) option,
      ?codex,
    ];
    if (options.isEmpty) {
      return _SetUpPill(
        label: disabledLabel,
        onTap: () => unawaited(showModelWelcome(context)),
      );
    }
    // A saved legacy selection remains identifiable, not selectable. Do
    // not silently choose the first API model in its place.
    final fallback = legacy ? null : session.fallbackModel;
    final picked = model.selected.label;
    return ComposerPicker(
      key: pickerKey,
      options: options,
      selected: model.selected,
      label: legacy
          ? disabledLabel
          : _label(model.selected, options, fallback: fallback),
      foreground: legacy || fallback != null ? AppColors.caution : null,
      // Each its name alone, one line; its maker's logo and its upstream's
      // heading tell the rest.
      describes: false,
      settingsOf: (option) => option.id == codex?.id
          ? const []
          : [
              ...session.modelSettings(option.id),
              ?_resumeAfterLimit(context, option.id),
              ?_autoResetCredits(context, option.id),
            ],
      tooltip: fallback == null
          ? tooltip
          : l10n.modelsFallbackHint(picked, fallback),
      menuWidth: 260,
      searchPlaceholder: l10n.modelsSearch,
      alwaysShowGroups: options.any(
        (option) =>
            option.group != null && option.group!.id != builtinProviderId,
      ),
      footers: [
        if (session.kernelContext.cwd case final String project
            when session.onDirectCodex)
          (
            label: Localizations.localeOf(context).languageCode == 'zh'
                ? '官方 Codex 登录'
                : 'Official Codex sign-in',
            icon: Icons.account_circle_outlined,
            onTap: () => unawaited(
              showDirectCodexModels(
                context,
                project,
                accountOnly: true,
                onSignedIn: session.restart,
              ),
            ),
          ),
        if (fallback != null)
          (
            label: l10n.modelsFallbackSwitchBack(picked),
            icon: Icons.undo_rounded,
            onTap: session.endModelFallback,
          ),
        if (SettingsOpener.maybeOf(context) case final open?)
          (
            label: ChannelSetup.channelBuild
                ? l10n.channelAccountTitle
                : l10n.modelsManage,
            icon: Icons.tune_rounded,
            onTap: () => open(SettingsSection.models),
          ),
      ],
      tapRegionGroupId: tapRegionGroupId,
      focusNode: focusNode,
      onSelected: (option) {
        if (option.id == codex?.id) {
          unawaited(_pickDirectCodex(context));
        } else {
          model.onSelected(option);
        }
      },
    );
  }
}

/// In the model's place while there is none: as its pill, in the accent,
/// a click away from setting one up.
class _SetUpPill extends StatelessWidget {
  const _SetUpPill({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accent;
    return HoverBuilder(
      cursor: SystemMouseCursors.click,
      builder: (context, hovered) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: OpticalControlSurface(
          tier: OpticalControlTier.chip,
          hovered: hovered,
          selected: true,
          semanticTint: accent,
          height: 22,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          borderRadius: BorderRadius.circular(11),
          fallbackDecoration: BoxDecoration(
            color: accent.withValues(alpha: hovered ? .2 : .12),
            border: Border.all(color: accent.withValues(alpha: .4)),
            borderRadius: BorderRadius.circular(11),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Codicons.sparkle, size: 13, color: accent),
              const SizedBox(width: 4),
              Text(label, style: TextStyle(color: accent, fontSize: 12)),
            ],
          ),
        ),
      ),
    );
  }
}
