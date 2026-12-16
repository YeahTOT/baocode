# Codex Direct implementation and acceptance plan

Base: official baocode-dev/baocode main at 2eddef5ea9fcab9dd95c466fe0dd112f29f46955. Develop on feature/codex-direct, without merging the older preview or modifying main.

## Contract
- Match AGY's model-first workflow: the composer exposes one way into Codex, through its model menu. No Codex entry in the manual agent menu. A draft becomes a native Codex session when the user chooses a Codex model offered by that project's App Server. Existing non-Codex conversations stay on their original engine; offer a new draft instead of silently converting.
- Run the official native CLI over stdio on the project host: Windows locally or the selected Linux SSH host via BaoCode's SSH daemon. Use the official ChatGPT login there; BaoCode does not import OAuth tokens or run a proxy. If CLI/login/route validation/connection fails, keep the draft and show the reason. No fallback to the old ChatGPT OAuth proxy, including on old ChatGPT sessions, retry, or automatic model/account failover. Preserve existing data. Leave unrelated AGY, Claude, and explicitly separate API providers unchanged.
- No mobile work, automatic old conversation migration, deployment to a user machine, or publication as a release.

## Work in order
1. Trace all legacy account, model selection, bridge, fallback, and request boundaries in upstream; add regression tests and block the legacy ChatGPT OAuth request path at its network boundary before adding native entry. Hide the old ChatGPT account setup and models in this build while retaining persisted data.
2. Implement bounded App Server transport and project-host launcher. Pin and verify the production protocol against the official CLI. Reject non-stock ChatGPT provider/routes before sending a prompt. Support project-host login and cancel without bringing credentials into the UI.
3. Wire the model picker to project-scoped model/list and bind session provenance to the selected backend. Keep Codex out of public agent choices; allow internal restoration by descriptor ID. Test keyboard and mouse selection, missing CLI, sign-out, wrong host, ambiguous model IDs, interrupted handoff, and absence of silent fallback.
4. Drive streaming, same-host thread start/resume/history, interruption, approval, diff/review, model effort, usage and reconnect via Codex RPCs. Preserve inputs across recoverable failures and do not automatically resend an ambiguous turn. Bound history IO. Do not claim exact ChatGPT Desktop parity without tests.
5. Verify route-rejection fixtures, picker widget tests, whole applicable suite, exact Windows package extraction/launch, and genuine isolated Linux SSH -> official Codex handshake. Report real authenticated Windows/SSH inference separately from mocks and signed-out checks.
