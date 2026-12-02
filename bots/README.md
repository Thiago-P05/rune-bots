# Bots for OpenCode Rune

Bots turns OpenCode agents into persistent teammates: each bot has a name, an animated avatar, one continuous chat, its own memory and scheduled routines. It is a thin layer over OpenCode's agents, sessions and Automations; it does not add its own agent runtime or scheduler.

## Requirements

- **Windows.** The plugin writes its files with PowerShell.
- **OpenCode Rune 1.13 or newer.**
- **Settings > Preferences > Interface layout > Side tabs.** Without Side tabs the Bots section of the sidebar is not drawn.
- For **routines**: OpenCode's experimental Automations enabled in your OpenCode config (`"automations": true`). Without it, creating or editing routines fails.

## Install

Copy this `bots` folder into your Rune plugins folder, **or** start the fork with `--plugin-dir` pointing at the folder that contains `bots`. Use one of the two methods, never both, and do not copy the plugin into the app's installation directory. Restart Rune to load it.

## Use

- Bots appear in the **Bots** section of the left sidebar. Click a bot to open its chat in the main view.
- The **gear** on a bot's row opens its settings panel: name, avatar, instructions, permission, memory and routines.
- **Settings > Bots** adds and removes bots, picks the main bot, and sets the bots folder and appearance.
- Only the **main bot** can read and change other bots through its `bots_*` tools: instructions, model, permission, skills and memories. Only a bot may use `bots_ask` to message another bot.

## Files it writes

Under `~/.config/opencode`:

- `agents/<id>.md` — the agent definition for each bot the plugin owns.
- `bots/<id>/MEMORY.md` — that bot's memory index.
- `bots/<id>/topics/*.md` — one file per memory topic.
- `bots/<id>/archive.md` — older wording of facts that have changed.

These files are regenerated from the bot record stored by the plugin.

## Privacy

Memory is kept as plain Markdown on your disk. A bot saves what it learns about you as hidden HTML comments at the end of its replies; the chat does not display them. Memories are learned only from conversations with you, never from messages from other bots or from routines. All memories (including facts you add yourself) are still placed in the prompt sent to your model provider for that bot's chats. Do not store passwords, keys or other secrets as memories. Messages between bots are delivered as text into the other bot's chat.

## Known limitations

- Windows only, because of the PowerShell file writes.
- Routines rely on OpenCode's experimental Automations API: they do not work when it is disabled or unavailable.
- A bot's settings panel is tied to an existing session; it does not open for a new/draft chat or Home.
- On hosts without the newer APIs, some features fall back: clicking a bot may open its settings instead of its chat, and the bot-to-bot tools may be absent.

## Contributing

Issues and pull requests are welcome. This is a hobby project and the more eyes the better. There are no automated
tests by design: load the plugin with `--plugin-dir` or the host's isolated checker and try it in the app. Keep
changes small, Luau `--!strict`, and add every user-facing string to both `locales/en.json` and `locales/es.json`.

## License

MIT. See `LICENSE`.

## Attribution

Third-party work and its license texts are in `THIRD_PARTY_NOTICES.md`:

- Base prompts in `base_prompts.luau`: from **OpenCode** (MIT).
- Avatars, their rigs and the motion/frame ports: **Open Bot Avatar v0.5.2** by Dominik Scholz (MIT); see
  `assets/avatars/LICENSE` and `assets/avatars/NOTICE.md`.
