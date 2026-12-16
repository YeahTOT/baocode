# Codex App Server Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Deliver the same Codex coding session on Windows, SSH and paired Android.

**Architecture:** Reuse the current BaoCode kernel/event UI. Use the official App Server over JSONL stdio locally and through the SSH daemon. Reconcile paired Android through the existing workspace bridge.

**Tech Stack:** Dart/Flutter, Codex App Server JSON-RPC, BaoCode SSH daemon and encrypted BaoLink.

**Spec:** `docs/superpowers/specs/2026-12-16-codex-app-server-design.md`

## Global Constraints
- Work only on feature/codex-app-server from d6b9d20. Do not inspect old branches.
- Windows x64, Linux SSH, Android. No iOS or old Desktop thread migration.
- Credentials remain on the execution host; no new exposed port; approval and sandbox remain enforced.
- Use official release CLI versions selected and recorded against generated schemas. The available alpha CLI's handshake is a smoke check, not the release target.

## Review Focus
- Partial lines, corrupted stdout, process exit while an RPC is pending.
- Local account A versus Linux account B, with no desktop fallback.
- Double delivery of approval or send after reconnect.
- A stopped turn with delayed notifications must not stop/resume another turn.
- Long-history list switches must not block stream rendering.

### Task 1: Production transport
Files: `lib/kernel/codex/codex_transport.dart`, new `lib/kernel/codex/codex_process_transport.dart`, new `test/codex_process_transport_test.dart`.
- [ ] Add fake-stdio tests for JSONL chunk splitting, interleaved requests, stderr, malformed stdout and close while pending.
- [ ] Run failing focused test with `flutter test test/codex_process_transport_test.dart`.
- [ ] Implement the existing CodexTransport interface over Process.start with an explicit executable and working directory, no shell, bounded drain and close. Initialize once, emit initialized, handle RPC errors/deadlines and reject pending calls on exit.
- [ ] Run fake subprocess tests plus isolated official binary handshake; commit transport.

### Task 2: Windows kernel lifecycle and UI
Files: `lib/kernel/codex/codex_kernel.dart`, `lib/kernel/kernel_registry.dart`, `test/kernel_test.dart`.
- [ ] Add fake RPC tests for account state, runtime models/default effort, create-resume exact thread, interruption, stale events, file and exec approvals, image and diff, with append-only event order assertions.
- [ ] Make the existing current-main mock-only kernel selectable with a production runtime; replace hard-coded catalog/sessionId/health with runtime results and maintain host/workdir-bound identity. Use official browser sign-in and source quota from that runtime. Keep approval controls keyed to original request/turn ID.
- [ ] Load only needed history, coalesce rendering notifications without dropping protocol events, and test independent workspaces/active-turn cancellation. Run `flutter test test/kernel_test.dart` plus Windows project acceptance. Commit local kernel.

### Task 3: Linux SSH backend
Files: `packages/bao_remote/lib/src/protocol.dart`, `packages/bao_remote/lib/src/server/remote_server.dart`, new `packages/bao_remote/lib/src/server/server_codex.dart`, `packages/bao_remote/lib/src/client/remote_client.dart`, new `lib/remote/remote_codex.dart`, new `packages/bao_remote/test/server_codex_test.dart`.
- [ ] Test daemon-owned stdio from target workspace/user, reconnection, wrong host/account and runtime unavailable. Record process/session IDs and check that disconnect does not replay a prompt or approval.
- [ ] Route the same kernel adapter by project host; start only an explicitly resolved official CLI under the existing daemon user, and add version-matched daemon protocol. Fail safely on incompatible daemon. Use account A/B fixtures and then a real disposable SSH user.
- [ ] Run daemon tests from its package and build matching daemon. Commit SSH backend.

### Task 4: Android same-session behavior and packaging
Files: `lib/link/workspace_bridge.dart`, `lib/link/link_quota.dart`, shared `packages/bao_link` contracts/tests if required, `test/link` tests. Existing Android release workflow: `.github/workflows/mobile.yml`.
- [ ] Probe an official installed APK first: create/select, send image, view diff and pending approval, stop and reconnect. Identify unsupported controls by measurement. Never equate successful pairing with feature parity.
- [ ] Test paired attach/reconnect with ordered stream, stable request IDs and one-time approval, including different local/remote account source. Expose the backend through existing workspace methods; extend the link only when necessary to cover a documented gap.
- [ ] If existing client is insufficient, implement a buildable Android companion in this fork using available pairing code and independent signing, then run the same acceptance matrix. No attempt to acquire upstream release secrets.
- [ ] Verify an APK install and exercise both local and SSH sessions with Android; commit integration and packaging changes.

### Task 5: Release gate
- [ ] Run analyzer and relevant Flutter/daemon/link suites. Build x64 Windows installer and matching Linux daemon; verify versions and hashes. Confirm Android install and whether the tested route uses the existing app or companion APK.
- [ ] Run the spec's manual matrix with actual accounts and Windows/SSH/Android. If a device or login is unavailable, name the blocker and keep that row unverified.
- [ ] Record cold start, switching and long output separately on the same PC and benchmark fixture. Publish evidence and only claim validated paths. No merge to main without separate instruction.
