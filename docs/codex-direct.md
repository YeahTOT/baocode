# BaoCode Codex Direct preview

This branch starts from BaoCode 2.0.14. Codex is available from **the model
picker → Add Codex models**, not from the Agent picker. Selection applies
to a new draft. Existing Claude Code, AGY and old proxy conversations are
not converted or imported.

The selected project's official Codex App Server owns login, model lists,
requests, tools, streaming and conversation data. BaoCode does not import
ChatGPT OAuth tokens, spoof the Codex client, fall back to the old proxy,
or start a local agent for an SSH project. A custom OpenAI or ChatGPT
endpoint is refused rather than overridden. This does not change the host's
operating-system DNS, proxy or firewall policy.

## Windows x64

Get the **BaoCode-Codex-Direct-win-x64** Actions artifact for this branch.
Extract the downloaded ZIP once. Run the `baocode.exe` at its root; keep
the adjacent `codex`, `remote` and `data` folders intact. `SHA256SUMS.txt`
covers the individual files, while GitHub's artifact digest covers the
whole ZIP. The ZIP is a development preview, not a stable installer.
Try it in a test Windows account or virtual machine, not over a working
BaoCode installation.

## Linux x64 over SSH

The Windows preview carries the matching BaoCode SSH daemon. In the model
picker choose **Install on the selected SSH host** when prompted. This
installs the verified official Linux x64 companion under the SSH user's
BaoCode data directory without overwriting an existing CLI. It needs
`curl`, `tar`, and GitHub access on that host. If you instead install
manually, put the **official native Codex 0.177.3** Linux x64 binary (not an
npm wrapper or project-local script) at `~/.local/bin/codex`.
Get the official `codex-x86_64-unknown-linux-musl.tar.gz` from
[OpenAI Codex 0.177.3](https://github.com/openai/codex/releases/tag/rust-v0.177.3).
Verify its SHA-256 before unpacking:

```text
bd983f2a0525cef736287e86eccc741b51867252eea891ecc2967ad6c83e191a  codex-x86_64-unknown-linux-musl.tar.gz
```

The unpacked binary must match
`09896056e5ecc23fa753f5bc300cdde6bf0226f5d09aa2fe9f3e7271bfc72d5e`.
Do not replace an unrelated existing CLI: test with a disposable Linux
account if that path is already occupied. Nothing needs a public
App Server port.

## Sign-in and first test

1. Open a new text-only chat in a disposable project and select **Add
   Codex models** in its model menu.
2. If the project host is signed out, start device sign-in, open the
   official page and enter the short code. Never paste account tokens into
   BaoCode. The login lives on the project host, not in the BaoCode model
   proxy.
3. Select an official model and ask it to reply only `OK`. Use a separate
   empty project for an approved file edit and diff review. Reopen the
   resulting BaoCode-owned Codex conversation to check history. If a send is
   unconfirmed after a disconnect, reopen the same conversation and check its
   history before sending again; BaoCode never resends automatically.

The CI SSH and Windows handshakes are signed-out tests. They do not
verify any particular ChatGPT account or subscription, nor guarantee
which models a signed-in account is entitled to use. Phone support and
importing other native Codex/Desktop histories are out of scope; supported
models can receive up to four PNG/JPEG/WebP images (2 MiB each) inline
through the same native App Server. History marks image attachments without
loading their full bytes. Unsupported inputs are not silently dropped.
