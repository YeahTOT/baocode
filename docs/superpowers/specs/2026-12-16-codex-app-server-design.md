# Codex App Server: Windows and SSH

## Goal
Run the official Codex engine from BaoCode without replacing its UI. Prioritize responsive coding workflows over cloning the general ChatGPT app.

## Scope
Windows x64 local projects, Linux over SSH under the configured SSH user,. Phone clients are deferred. No migration of existing ChatGPT Desktop conversations, or reuse of old feature branches. Base: d6b9d20.

## Approaches
Reuse BaoCode's current kernel, with official App Server as a separate backend. This preserves the editor, approval UI,. A model-only proxy cannot provide Codex thread lifecycle, approvals or tool state. Neither is used.

## Design
Use official JSONL stdio on the execution host. The desktop owns its local process; the authenticated SSH daemon owns the remote process. Select model, reasoning effort and quota from the active host/account, never silently fall back to the desktop account. Credentials stay on the execution host; do not read/export token files or log their contents. Keep Codex thread IDs bound to host/user/workspace and restore without replaying turns or approval responses.


## Acceptance
On Windows shell and Linux SSH: official sign-in, active identity, model/effort, new and resumed sessions, streamed output, command/file approval, interrupt, diff, screenshot, and reconnect. Disconnect SSH while a request is pending; ensure there is no implicit approval, duplicate command or duplicate turn. Ensure behavior with different accounts and unavailable quota. Capture reproducible local cold-start, session-switch and long-output timings; report comparison with ChatGPT Desktop only when measured on the same Windows machine. Produce Windows x64 test installer, and corresponding Linux daemon. CI builds and fake-server tests alone do not satisfy live acceptance.
