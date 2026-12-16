# Codex in the composer model menu

Selecting a GPT model should work from the same menu as Antigravity. A GPT row here is an official Codex App Server model from the current project's host, not an existing ChatGPT proxy model with a similar label.

- In a new draft, open the menu to load the alternate driver's model choices. Do not start a Codex process on app startup or ask the provider to list models on every rebuild.
- Choosing a model adopts that driver automatically, preserving the editor draft and project. Model identity includes the driver, so duplicate raw model IDs cannot route to the wrong backend.
- Keep the existing lock after the first sent message or when reopening a native session. A Codex thread ID is not a Claude/AGY session ID, and we do not silently export conversation contents or replay work to a different account or provider. Keep in-driver changes available after sending.
- Show loading/not available when no GPT choices have been returned. Never guess model names or fall back to a proxy/local account for an SSH project.
- Test automatic model selection with the same raw model ID in both drivers, draft preservation, host/context, and rejecting stale picks once a conversation begins. Verify the Flutter selection path and build in CI; native signed-in Windows/SSH acceptance remains separate.
