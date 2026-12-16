import 'dart:async';

import 'package:flutter/material.dart';

import '../../kernel/codex_direct/catalog.dart';
import '../../kernel/codex_direct/device_login.dart';
import '../../kernel/codex_direct/project_runtime.dart';
import '../../kernel/codex_direct/rpc.dart';
import '../../kernel/codex_direct/ssh_install.dart';
import '../../workspace/editor_launcher.dart';

Future<CodexModelSelection?> showDirectCodexModels(
  BuildContext context,
  String project, {
  bool accountOnly = false,
  VoidCallback? onSignedIn,
}) => showDialog<CodexModelSelection>(
  context: context,
  builder: (_) =>
      _CodexModels(project, accountOnly: accountOnly, onSignedIn: onSignedIn),
);

class _CodexModels extends StatefulWidget {
  const _CodexModels(
    this.project, {
    required this.accountOnly,
    this.onSignedIn,
  });
  final String project;
  final bool accountOnly;
  final VoidCallback? onSignedIn;

  @override
  State<_CodexModels> createState() => _CodexModelsState();
}

class _CodexModelsState extends State<_CodexModels> {
  CodexProjectRuntime? _runtime;
  CodexHostCatalog? _catalog;
  CodexDeviceChallenge? _challenge;
  String? _error;
  bool _busy = true;
  bool _needsSshCompanion = false;
  Completer<void>? _installCancel;

  bool get _zh => Localizations.localeOf(context).languageCode == 'zh';
  String _text(String en, String zh) => _zh ? zh : en;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final runtime = await CodexProjectRuntime.open(
        widget.project,
        onEvent: (_) {},
        onServerRequest: (request) {
          if (request['id'] case final id?) {
            _runtime?.connection.rpc.replyUnsupported(id);
          }
        },
      );
      if (!mounted) {
        await runtime.close();
        return;
      }
      _runtime = runtime;
      final catalog = await runtime.loadModels();
      if (mounted) setState(() => _catalog = catalog);
    } on CodexSshSetupNeeded {
      if (mounted) setState(() => _needsSshCompanion = true);
    } on Object catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _installSshCompanion() async {
    if (_busy) return;
    final cancel = _installCancel = Completer<void>();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await installCodexOnSshProject(widget.project, cancel: cancel.future);
      if (!mounted) return;
      setState(() => _needsSshCompanion = false);
      await _load();
    } on Object catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      _installCancel = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  String _message(Object error) => error is CodexDirectRpcException
      ? error.message
      : _text(
          'The official Codex App Server is unavailable on this project host.',
          '此项目主机上的官方 Codex App Server 不可用。',
        );

  Future<void> _signIn() async {
    final runtime = _runtime;
    if (runtime == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final challenge = await runtime.login.start();
      if (!mounted) return;
      setState(() {
        _challenge = challenge;
        _busy = false;
      });
      final outcome = await challenge.outcome;
      if (!mounted) return;
      setState(() => _challenge = null);
      if (outcome == DeviceLoginOutcome.signedIn) {
        final catalog = await runtime.loadModels();
        if (mounted) {
          setState(() => _catalog = catalog);
          if (catalog.account == CodexHostAccount.chatgpt) {
            widget.onSignedIn?.call();
          }
        }
      } else if (outcome != DeviceLoginOutcome.canceled) {
        setState(
          () =>
              _error = _text('Codex sign-in did not complete.', 'Codex 登录未完成。'),
        );
      }
    } on Object catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _installCancel?.complete();
    if (_runtime case final runtime?) {
      unawaited(runtime.close().catchError((Object _) {}));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final catalog = _catalog;
    final challenge = _challenge;
    return AlertDialog(
      title: Text(
        widget.accountOnly
            ? _text('Official Codex sign-in', '官方 Codex 登录')
            : _text('Official Codex models', '官方 Codex 模型'),
      ),
      content: SizedBox(
        width: 390,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_busy) const LinearProgressIndicator(),
              if (_error case final error?) Text(error),
              if (_needsSshCompanion) ...[
                Text(
                  _text(
                    'Install the verified official Codex 0.177.3 on this Linux SSH host. Existing CLIs stay untouched.',
                    '在当前 Linux SSH 主机安装已校验的官方 Codex 0.177.3，不覆盖现有 CLI。',
                  ),
                ),
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => unawaited(_installSshCompanion()),
                  child: Text(
                    _text('Install on the selected SSH host', '安装到当前 SSH 主机'),
                  ),
                ),
              ] else if (challenge != null) ...[
                Text(
                  _text(
                    'Enter this code on the official OpenAI page.',
                    '在 OpenAI 官方页面输入此代码。',
                  ),
                ),
                SelectableText(challenge.code),
                TextButton(
                  onPressed: () =>
                      unawaited(openExternal(challenge.url.toString())),
                  child: Text(_text('Open official sign-in page', '打开官方登录页面')),
                ),
                TextButton(
                  onPressed: () => unawaited(_runtime?.login.cancel()),
                  child: Text(_text('Cancel sign-in', '取消登录')),
                ),
              ] else if (catalog?.account == CodexHostAccount.signedOut)
                TextButton(
                  onPressed: _busy ? null : () => unawaited(_signIn()),
                  child: Text(
                    _text(
                      'Sign in to ChatGPT on this project host',
                      '在此项目主机登录 ChatGPT',
                    ),
                  ),
                )
              else if (catalog?.account == CodexHostAccount.unsupported)
                Text(
                  _text(
                    'This host is not using a ChatGPT login. BaoCode will not send via another provider.',
                    '此主机未使用 ChatGPT 登录。BaoCode 不会改走其他提供商。',
                  ),
                )
              else if (catalog != null && widget.accountOnly)
                Text(
                  _text(
                    'This project host is signed in to ChatGPT.',
                    '此项目主机已登录 ChatGPT。',
                  ),
                )
              else if (catalog != null) ...[
                if (catalog.models.isEmpty)
                  Text(
                    _text(
                      'No models are available to this account.',
                      '当前账户没有可用模型。',
                    ),
                  ),
                for (final model in catalog.models)
                  ListTile(
                    title: Text(model.label),
                    subtitle: Text(model.slug),
                    onTap: () => Navigator.of(context)
                        .pop((model: model, tuning: catalog.tuning[model.id])),
                  ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(_text('Close', '关闭')),
        ),
      ],
    );
  }
}
