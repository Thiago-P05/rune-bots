# Rune Bots

Persistent bots for [OpenCode Rune](https://github.com/anomalyco/opencode-rune): each bot is an OpenCode agent with a
name, an animated avatar, one continuous chat, its own memory and scheduled routines. A thin layer over OpenCode's
agents, sessions and Automations; it does not add its own agent runtime or scheduler.

> **Status: 0.1.0, Windows only.** See the plugin README for requirements and known limitations.

The plugin lives in [`bots/`](bots/README.md), with its own README, changelog and license. This repository adds the
isolated plugin checker and the manifest schema used while developing it.

## Install

Copy `bots/` into your Rune plugins folder, **or** start Rune with `--plugin-dir` pointing at a folder that contains
`bots/`. Use one of the two methods, never both, and do not copy the plugin into the app's installation directory.
Restart Rune to load it.

Requirements: Windows, OpenCode Rune 1.13 or newer, **Side tabs** layout, and `"automations": true` for routines.

## Repository layout

| Path | What it is |
| --- | --- |
| `bots/` | The plugin: `plugin.toml`, Luau modules, locales, avatar rigs, README and changelog |
| `dev/check.ps1` | Loads a plugin in an isolated Rune instance and prints what the host logs about it |
| `plugin.schema.json` | Schema for `plugin.toml` (editor hint; not loaded by the app) |

## Development check

```powershell
powershell -ExecutionPolicy Bypass -File dev/check.ps1 -Only bots -Root "$env:TEMP\rune-bots-check"
```

Use a different `-Root` per run. For the daily build of Rune, add
`-Exe D:/path/to/opencode-desktop.exe`. The isolated instance replaces the OpenCode background service while it
runs, so do not run it from inside the app you are using.

## Contributing

Issues and pull requests are welcome; this is a hobby project and the more eyes the better. Keep changes small,
Luau `--!strict`, and add every user-facing string to both `bots/locales/en.json` and `bots/locales/es.json`.

## License

MIT. See [`LICENSE`](LICENSE). Third-party work (OpenCode base prompts, Open Bot Avatar) is listed in
[`bots/THIRD_PARTY_NOTICES.md`](bots/THIRD_PARTY_NOTICES.md).
