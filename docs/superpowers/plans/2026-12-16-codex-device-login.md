# Host-bound Codex device sign-in

- Add an explicit Sign in to Codex action to the model menu when the current project host's official CLI is signed out and its provider/endpoint settings pass verification. Do not begin sign-in when discovering models or replace an existing API-key account.
- Request a managed device challenge via the existing App Server pipe. Accept only the official HTTPS device page and a valid code. The user explicitly opens the page on the desktop; BaoCode never handles credentials. Keep the code only in the dialog, never in logs, history or persistent storage.
- Match completion to the challenge's login ID, then read the host's ChatGPT account and reload its verified model catalog. Cancel on dialog dismissal, host change, timeout or pipe loss. Never copy an auth file or token between local and SSH hosts.
- Verify no-network protocol cases for mismatched ID/URL, early completion and cancellation. A widget fixture must confirm startup/discovery does not log in and only an explicit click requests the challenge on the selected host. Separately run native packaging; do not count mocked sign-in as a real account or turn.
