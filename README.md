<div align="center">

# Rune Bots

**Persistent teammates for OpenCode Rune: a face, one continuous chat, invisible memory, routines and animated avatars.**

[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/anak1n-twelf/rune-bots?label=release)](https://github.com/anak1n-twelf/rune-bots/releases/latest)
[![Platform](https://img.shields.io/badge/platform-Windows-2ea44f)](bots/README.md#compatibility)

[Features](bots/README.md#feature-tour) · [Install](bots/README.md#installation) · [How memory works](bots/README.md#how-memory-works) · [Español](bots/README.es.md)

</div>

![Rune Bots](bots/docs/images/hero.svg)

Bots turns OpenCode agents into persistent teammates. Each bot is still an OpenCode agent, with its own session,
skills and permissions; the plugin gives it a name, an animated avatar, one continuous chat, a place in the sidebar,
a memory and scheduled routines. It is a thin layer: no second agent runtime, no second scheduler, no database.

## What you get

- **One continuous chat per bot**, kept for as long as OpenCode keeps the session, opened from the sidebar.
- **Quiet memory**: the bot learns from you without announcing it. The chat view does not render the hidden HTML marker;
  the transcript still contains it. See [Privacy](bots/PRIVACY.md).
- **Native settings panel** for behavior, memory, team and routines.
- **Routines** as OpenCode Automations, with a Run now button and a hidden marker that keeps their turns out of memory.
- **23 animated avatars** with six states and five materials.
- **A main bot** that can read and change the others through `bots_*` tools; other bots can message each other with
  `bots_ask`.

![Bots settings](bots/docs/images/settings.png)

## Install

1. Copy `bots/` into your Rune plugins folder, **or** start Rune with `--plugin-dir` pointing at the folder that
   contains it. Never both.
2. Restart Rune. Requirements: **Windows**, **OpenCode Rune 1.13+**, **Side tabs** layout, and `"automations": true`
   for routines.
3. Open **Settings › Bots**, add a bot or adopt an existing agent, and pick a main bot.

Read the full guide in [`bots/README.md`](bots/README.md), including the settings panel, memory model, privacy and
compatibility. The Spanish version is [`bots/README.es.md`](bots/README.es.md).

## Install with an agent

Copy this prompt into OpenCode (or any agent with shell access) on the Windows machine:

```text
Install the Bots plugin for OpenCode Rune on this Windows machine.

Source: https://github.com/anak1n-twelf/rune-bots (latest release)
Target: %APPDATA%\rune-opencode\plugins\bots

1. Read the latest release with the GitHub API. Pick the asset named bots-*.zip and download it to a temp folder.
2. Check that the zip contains bots/plugin.toml and bots/init.luau, and read the version from plugin.toml.
3. If the target exists and is a junction or reparse point, stop and tell me: that is a development checkout and I
   should update it with git pull instead. Do not replace it.
4. If the target exists as a normal folder, copy it to %APPDATA%\rune-opencode\plugin-backups\bots-<timestamp> first.
5. Replace the target with the bots/ folder from the zip.
6. Do not touch %USERPROFILE%\.config\opencode. Bot memory and agent files live there. Do not start, restart or
   reconfigure Rune.
7. Report the installed version and tell me to reload: Settings > Extensions > Plugins > Bots > Reload (or restart
   Rune).

If anything fails, stop and show me the error. Do not delete anything outside the target and the backup folder.
```

## Updating

Rune updates the app, not its plugins: a plugin is a folder the host reads at startup. A new release is installed by
replacing the `bots` folder and reloading (**Settings › Extensions › Plugins › Bots › Reload**). Memory and agent files
live under `%USERPROFILE%\.config\opencode`, outside the plugin, so they survive. From a checkout:

```powershell
powershell -ExecutionPolicy Bypass -File dev/update.ps1 -Check
powershell -ExecutionPolicy Bypass -File dev/update.ps1
```

It downloads the latest release, backs up the installed folder, replaces it and prints the reload step. Details:
[Updating](bots/README.md#updating).

## Repository layout

| Path | What it is |
| --- | --- |
| `bots/` | The plugin: manifest, Luau modules, locales, avatar rigs, docs and images |
| `dev/check.ps1` | Loads a plugin in an isolated Rune instance and prints what the host logs about it |
| `plugin.schema.json` | Schema for `plugin.toml` (editor hint) |

## Development

```powershell
powershell -ExecutionPolicy Bypass -File dev/check.ps1 -Only bots -Root "$env:TEMP\rune-bots-check"
```

Use a different `-Root` per run. Add `-Exe D:/path/to/opencode-desktop.exe` for the daily build. The isolated instance
replaces the OpenCode background service while it runs, so do not run it from inside the app you are using.

There are no automated UI tests: load the plugin and look at the app. Keep changes small, Luau `--!strict`, and add
every user-facing string to both locales.

## Project

- [Privacy](bots/PRIVACY.md) — where memory lives, what reaches the model provider, routines and the secret check.
- [Security](SECURITY.md) — PowerShell file writes and how to report a vulnerability.
- [Contributing](CONTRIBUTING.md) — license of contributions, locales and the test plan.
- [Code of conduct](CODE_OF_CONDUCT.md).

## License

MIT. See [`LICENSE`](LICENSE). Third-party work is listed in
[`bots/THIRD_PARTY_NOTICES.md`](bots/THIRD_PARTY_NOTICES.md).
