# Security

Bots is local code. It runs inside OpenCode Rune with the privileges of the user who launched the app. On Windows it
writes files through PowerShell (`agentfile.luau`):

- Agent definitions: `~/.config/opencode/agents/<agent>.md`
- Memory: `~/.config/opencode/bots/<agent>/` (`MEMORY.md`, `topics/*.md`, `archive.md`)

Review the source before you install it. Do not install it into the application directory, and do not enable it both
from the profile and from `--plugin-dir`.

The pattern check that skips memory lines resembling a password, token, key, PIN, or card number is not a security
boundary. See `bots/PRIVACY.md`.

## Reporting a vulnerability

Report vulnerabilities privately with a GitHub Security Advisory on this repository. Please do not file a public issue
for a problem that is still unfixed. We will acknowledge a report within 7 days.

In the report, include the plugin version, the Rune version, and a minimal way to reproduce the issue. Do not include
real session transcripts, memory files, or credentials.
