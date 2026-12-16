# Codex App Server progress

- Scope: Windows x64 and Linux SSH. Phone clients deferred by owner. No main or old-branch work.
- JSONL transport: failing test observed before implementation; standalone Dart fixture now passes, including Unicode frames and stderr separation. RPC fixture adds out-of-order replies, server errors, approval requests and EOF cleanup. Targeted analyzer passed.
- Official CLI: isolated Linux `initialize` handshake passed with no login. Authentication, execution, Windows UI and remote end-to-end not yet tested.
- Next: consume the tested RPC core in the current-main Codex kernel. Cover `initialized`, thread ID/resume, dynamic models, turn failure/interrupt and existing approvals before activating the desktop registry.
- SSH: current `RemoteClient.start` already supports buffered stdout/stderr/stdin and typed process exit. Prefer that authenticated channel over adding a new SSH protocol method if its reconnect semantics meet the requirements; a lost connection must never replay a turn or approval. Validate against a real disposable SSH project.
- Flutter SDK bootstrap uses the repository-pinned 3.47.5 tag. Run the adjacent fake-server kernel tests and verify build/test runner availability. Do not claim a Windows installer or SSH sign-in test yet.

## Session wiring
- Mock-gated Codex kernel now uses the tested RPC and session; it waits for initialize, sends initialized, scopes to project cwd and opens/resumes the correct thread. Interrupt waits for server completion; disconnect reports interruption, not success. A turn with unknown delivery is never replayed.
- Three standalone Dart checks and targeted analysis passed. Flutter kernel tests were added but have not yet run; local Flutter bootstrap is unavailable. Registry activation, live account/model discovery and SSH routing remain open.
- Official CLI 0.172.0-alpha.2 accepted initialize. Live unauthenticated thread creation was blocked by the runner's App Server filesystem sandbox (socket-directory ownership/mode); resume and actual prompting remain unverified. Do not relax the sandbox for this smoke test.

## Project-host transport
- The local and SSH process paths share one JSONL codec. Tested one-byte chunks across multibyte UTF-8, stderr isolation, permanent remote loss, and exactly one attempted write for an unacknowledged RPC. Added a project-host launcher using the existing authenticated SSH client and stdio only; it is not activated in the registry.
- Next: validate Flutter kernel and host routing in CI, then connect the launcher to a lazy-starting desktop kernel and validate discovery/account/login before enabling the registry. Real SSH reconnect/host auth and Windows package remain unverified.

## Opt-in desktop preview
- Baseline GitHub Actions run 49741670962 passed pinned Flutter dependency setup and the Codex adapter group.
- The new build flag `--dart-define=BAOCODE_CODEX_PREVIEW=true` exposes the preview without changing default builds. It starts once on the project host, checks for an existing official ChatGPT sign-in without refreshing or copying tokens, and reads the paginated model catalog. It refuses API-key and other account routes rather than silently spending on them.
- A pure Dart fixture covers discovery pagination, hidden/duplicate models, signed-out versus ChatGPT identity, and quota shape. Quota is not yet surfaced in the UI. Images are not advertised until the path is implemented.
- Added Flutter tests for opt-in registry, lazy initialization, host-supplied models and account mismatch. Windows packaging, device-code onboarding, live SSH login, effort, images and historical paging are still outstanding.

## Desktop preview build and controls
- Preview CI identified a duplicate selector and an incorrect initial health value. The stale selector was removed, and mock/preview constructors now initialize their own ready/idle states. The registry test covers the idle state before a process is launched.
- Windows x64 preview CI compiles with the opt-in define and archives the complete Release bundle with a SHA-256 file, not an Inno Setup installer. Do not run the prototype against a working BaoCode profile; a ZIP avoids installer replacement, not shared app data. Native GUI startup and signed-in local/SSH sessions are still acceptance gates.
- The Windows launcher resolves a native codex.exe from absolute local PATH entries (or the caller can supply an absolute native executable), not project-local search or shell wrappers. The SSH path continues to use the configured host's existing authenticated daemon.
- Model effort values come from the selected host's model catalog. An unsupported selection is ignored and only a supported value goes to turn/start. The usage panel queries that connection's limits on demand; missing limits are unavailable, never treated as zero. Six standalone Dart test scripts and targeted pure-Dart analysis passed. Flutter and Windows jobs must verify the updated commit.

## Registry test and matching SSH daemon
- Root cause of the repeated registry-test failure: test/flutter_test_config.dart deliberately replaces KernelRegistry.all with mock descriptors. Check the immutable compiled-in defaults in this test; don't change the global harness. Preview source still initializes idle.
- A portable build alone is local-only: this branch speaks BaoCode SSH protocol 14, while the stock 2.0.13 server uses 13. Compile Linux SSH daemons from the exact CI revision and place VERSION and the uncompressed binaries under remote/ beside the EXE. Do not publish or reuse the official release manifest for this preview. GitHub CI and live SSH verification pending.
- App startup still uses the standard session-wide Windows mutex. Test from a disposable Windows VM or separate Windows sign-in and confirm the actual running EXE path. A data-directory override alone cannot prevent a successful handoff to the stable process. Do not stop a user's working session or claim a measured speedup before comparison.

## First verified preview artifact
- Run 49757965294 passed Flutter checks and the Windows x64 bundle on 6e354b8. Downloaded and verified inner ZIP SHA-256 `83d1c1115d2da4750f4e75d5a64248ade03cc23429b1a3c4894c797bc24875c8`, archive integrity, and all three bundled Linux daemons (remote version 2.0.13.46-0247ab96b46d).
- Ran the packaged Linux x64 server in an isolated temporary data directory: protocol 14, process/start and bidirectional process RPC successfully carried initialize, initialized and signed-out account/read to/from official Codex 0.172.0-alpha.2. Tested native Linux stdio separately. No SSH network, account sign-in, or model calls.
- Added a separate hosted Windows smoke job: run the exact checksummed release EXE with a fresh profile; verify the running executable path and a top-level window. Independently smoke official Codex's signed-out stdio after verifying the published asset digest. Checking a window is not a substitute for the end-to-end GUI/SSH workflow or a speed comparison.

## Windows native smoke and model menu preference
- Run 49762131929 passed the Windows x64 GUI launch and signed-out native Codex handshake at 6e45a70. No live sign-in, model turn, or SSH network test.
- Owner asked to pick GPT in the composer model menu like AGY rather than switching Agent manually. Route a new draft to the selected project's official Codex driver; existing native sessions keep their original driver and account. See 2026-12-16-codex-model-picker.md. CI should check the actual composer menu as well as the catalog/turn routing fixture.
- Added a hosted true SSH smoke: only a loopback Docker host with fresh key pair, host key pinned before OpenSSH connects, matching compiled daemon, and verified official Linux CLI. Tests the production SshHosts and startProjectCodex path in a project folder containing a space, then signed-out account/read with no login, thread or model calls. Full run pending; reconnect during a live conversation still pending.

## Native results and direct route guard
- c93b63c run 49767383372: Windows picker/adapter, exact native bundle launch and signed-out Windows CLI all passed. Re-downloaded inner portable ZIP and verified SHA-256 `f7792c04a2662246f1cbd62f2e6d106b2ee15100b02bf062d0471268b7b7f45e` (53,679,413 bytes, matching Linux servers 2.0.13.46-0247ab96b46d). Linux SSH readiness key authentication passed, but the Dart integration test did not compile because the SSH types were not imported. 4ce6d84 adds the missing import and reruns (49771443281).
- A ChatGPT login alone does not identify an inference endpoint. Pinned official CLI signed-out stdio was probed locally with temporary stock, custom-provider, openai_base_url and chatgpt_base_url configurations. Verify effective project config and built-in provider before selecting models and again before forwarding a prompt. A different or unreported thread provider, endpoint override, or unavailable route data must stop the preview; don't modify host config or emit private configuration. Authentication, endpoint and provider identity are separate checks.
- The no-network fixtures cover exact host-selected GPT, default effective configuration, endpoint/lookalike rejection, and a new or resumed thread reporting a different provider before turn/start. Pinned Linux CLI stock route passed signed out. Flutter, Windows and real SSH still need to pass this revision; do not call signed-out configuration checks a logged-in inference test.

## Single-layer Windows ZIP and signed-out login
- The user observed Windows Explorer reject the nested c93b63c ZIP even though the same published bytes passed Windows PowerShell Expand-Archive and hash checks. The failure mode is in extraction, not app startup. 8a4d3d0 removes nested ZIP construction, emits per-file hashes, and runs Explorer against the exact GitHub-generated ZIP (49775015307).
- 4ce6d84 and 6474ac6 passed the true loopback Linux SSH fixture, matching daemon, native Windows startup and official signed-out stdio. The route guard is exercised on the exact pinned Windows/Linux binary; still no user credentials or signed-in prompt were used.
- Device-code sign-in is wired to an explicit menu action on a verified, signed-out project host. See 2026-12-16-codex-device-login.md. No browser opens on discovery or without clicking in the dialog; the only accepted verification URL is the built-in OpenAI page. The code is discarded, and the catalog refreshes only after the matching completion event and verified ChatGPT account. Local protocol checks pass; Flutter and native CI for UI are pending.
