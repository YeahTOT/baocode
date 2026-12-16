# Codex App Server: Windows, SSH, Android

## Goal
Run the official Codex engine from BaoCode without replacing its UI. Prioritize responsive coding workflows over cloning the general ChatGPT app.

## Scope
Windows x64 local projects, Linux over SSH under the configured SSH user, and paired Android. No iOS, migration of existing ChatGPT Desktop conversations, or reuse of old feature branches. Base: d6b9d20.

## Approaches
Reuse BaoCode's current kernel and mobile bridge, with official App Server as a separate backend. This preserves the editor, approval UI, and pairing. A model-only proxy cannot provide Codex thread lifecycle, approvals or tool state; exposing the server directly to Android would bypass the existing pairing boundary. Neither is used.

## Design
Use official JSONL stdio on the execution host. The desktop owns its local process; the authenticated SSH daemon owns the remote process. Select model, reasoning effort and quota from the active host/account, never silently fall back to the desktop account. Credentials stay on the execution host; do not read/export token files or log their contents. Keep Codex thread IDs bound to host/user/workspace and restore without replaying turns or approval responses.

Android is a paired client of the desktop workspace, not a Codex server client. Preserve one canonical session and permission request state. On reconnect snapshot/reconcile with sequence and stable IDs; a pending approval stays single-use. No new listening port. Existing upstream Android app compatibility must be demonstrated. The official Android workflow checks out a separate repository with a deploy key and signs with upstream credentials not available to this fork. If the released APK cannot cover the required flows, a buildable companion APK using available sources and fork-owned test signing is a separate deliverable; do not assume or request upstream private signing keys.

## Acceptance
On Windows shell and Linux SSH: official sign-in, active identity, model/effort, new and resumed sessions, streamed output, command/file approval, interrupt, diff, screenshot, and reconnect. From paired Android: repeat these supported actions against the same live local/SSH sessions, and disconnect while an approval is pending; assert no implicit approval, duplicate command or duplicated turn. Validate both local and SSH on Android and distinguish emulator versus physical device. Ensure behavior with different accounts and unavailable quota. Capture reproducible local cold-start, session-switch and long-output timings; report comparison with ChatGPT Desktop only when measured on the same Windows machine. Produce Windows x64 test installer, corresponding Linux daemon and a tested Android package path. CI builds and fake-server tests alone do not satisfy live acceptance.
