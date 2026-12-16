import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../ide/ide_modal.dart';
import '../../kernel/agent_kernel.dart';
import '../../l10n/l10n.dart';
import '../../workspace/editor_launcher.dart' show openExternal;

/// Starts only from an explicit action in the picker for this project's host.
Future<void> showCodexSignIn(
  BuildContext context,
  OffersDeviceSignIn signIn,
  String host,
) => showIdeModal<void>(
  context,
  builder: (_) => _CodexSignInDialog(signIn: signIn, host: host),
);

class _CodexSignInDialog extends StatefulWidget {
  const _CodexSignInDialog({required this.signIn, required this.host});

  final OffersDeviceSignIn signIn;
  final String host;

  @override
  State<_CodexSignInDialog> createState() => _CodexSignInDialogState();
}

class _CodexSignInDialogState extends State<_CodexSignInDialog> {
  ({String code, Uri url, Future<bool> confirmed})? _challenge;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_begin());
  }

  Future<void> _begin() async {
    final challenge = await widget.signIn.beginDeviceSignIn();
    if (!mounted) return;
    if (challenge == null) {
      setState(() => _failed = true);
      return;
    }
    setState(() => _challenge = challenge);
    final confirmed = await challenge.confirmed;
    if (!mounted) return;
    setState(() {
      _challenge = null;
      _failed = !confirmed;
    });
    if (confirmed && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
    _challenge = null;
    widget.signIn.cancelDeviceSignIn();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final challenge = _challenge;
    return IdeModal(
      title: l10n.accountsBrowserTitle('Codex'),
      subtitle: widget.host,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_failed)
            Text(l10n.remoteFailSignInRequired)
          else if (challenge == null)
            Text(l10n.accountsBrowserStarting)
          else ...[
            Text(l10n.accountsBrowserDetail(challenge.url.host)),
            const SizedBox(height: 8),
            SelectableText(challenge.code),
            const SizedBox(height: 8),
            Text(l10n.accountsBrowserWaiting),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: challenge.code));
                if (mounted && identical(_challenge, challenge)) {
                  await openExternal(challenge.url.toString());
                }
              },
              child: Text(l10n.accountsCopyAndOpen),
            ),
          ],
        ],
      ),
    );
  }
}
