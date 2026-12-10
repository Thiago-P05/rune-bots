# Changelog

## 0.7.4 - 2026-12-10

### Windows

- **Fixed bot creation hanging forever on Windows:** the memory and agent-file writers were spawned as
  `powershell -Command <script>`, and `powershell.exe` re-parses its own command line, so the double quotes
  embedded in the writer scripts cut the script short and PowerShell waited on stdin forever. Scripts now
  travel as UTF-16LE base64 via `-EncodedCommand` (`AgentFile.powershellArgs`), which carries no quotes at all.
  `-ExecutionPolicy Bypass` is gone with `-Command`: execution policy does not apply to inline commands.
  Thanks to @Thiago-P05 (#4).

## 0.7.3 - 2026-12-08

### Voice calls

- **Call-end visual summary:** the end-of-call post now asks the bot for one native `ui` outline
  (box/item/kv/chips, compact budgets) before the prose summary and verbatim transcript, so a call
  closes with a tidy card in the timeline. The prompt carries the outline template inline and forbids
  skill/tool hunting for the syntax, so the summary still lands when no `rune-ui` skill is installed
  (incident 2026-12-09: the summary turn hung scanning the disk for `SKILL.md`).

## 0.7.2 - 2026-12-08

### Voice calls

- **Fixed Fish Client Tool delegation end-to-end:** the call page read tool arguments from `arguments`/`parameters`, but the Fish wire protocol carries them in `params`, so `question` arrived empty, think answered `rejected`, and the agent improvised that it could not access the hardware/files. The handler now reads `params` first (fallbacks kept) and diag-logs `client_tool: call`/`result`.
- **Fixed bot runtime resolution on Linux:** `runeDataDir()` only looked under a Windows `AppData` path, so the Rune database was never found on Linux and think fell back to the tool-less deep model. It now also resolves the XDG data dir (`~/.local/share/rune-opencode`) and macOS Application Support.

## 0.7.1 - 2026-12-08

### Voice calls

- **Fixed `think_with_opencode` delegation on Linux/macOS:** the OpenCode engine defaulted to the Windows
  desktop app's bundled `opencode-cli.exe`, so on other platforms model listing found nothing, the engine
  never started, and think calls fell through to a 404. The CLI now defaults to `opencode` on PATH off
  Windows (`OPENCODE_CLI` still wins), boot failures are logged with the CLI path, `/api/health` no longer
  reports the bridge up when the engine failed, think routes answer 503 `failed` instead of 404 while the
  engine is down, and the browser providers relay the server's failure summary to the voice model.

## 0.7.0 - 2026-12-07

### Voice calls

- **Zero-tunnel Client Tools:** all four providers — **Fish Audio**, **OpenAI**, **ElevenLabs** and **Grok / xAI** —
  run `think_with_opencode` as a Client Tool inside the page, over the call's own real-time channel. The provider asks
  the page for the answer and the page reaches the loopback server, so a call needs only the provider key: no public
  URL and no exposed port.
- **Real-time voice calls (`bots/call/`):** talk with any bot over WebRTC/WebSocket via **Fish Audio**, **OpenAI**
  (Realtime & GPT-Live), **ElevenLabs Agents**, or **Grok / xAI**.
- **OpenCode integration:** `bots_call` tool and `think_with_opencode` (runs the real bot agent with
  tools/skills/memory and returns a spoken summary).
- **Per-bot call settings & autocall:** configure provider, voice, language, and instructions per bot; command palette
  and `bots_call` support `?autocall=1` when `autoDial` is enabled; owned bot prompts document `bots_call` when voice
  calls are available.
- **Agent & user setup guides (EN + ES):** added [`call/AGENT_SETUP_GUIDE.md`](call/AGENT_SETUP_GUIDE.md),
  [`call/AGENT_SETUP_GUIDE.es.md`](call/AGENT_SETUP_GUIDE.es.md), and [`call/GUIDE.md`](call/GUIDE.md) so OpenCode
  agents and users can configure providers, `.env` keys, and troubleshoot voice calls.

### Knowledge, skills, templates & panel rework

- **Per-bot knowledge & bot-only skills:** attach knowledge documents to a bot and toggle skills scoped only to that
  bot.
- **Shareable templates:** export and import `.bot.json` bot templates.
- **Panel & settings rework:** reorganized bot settings into tabs and migrated legacy routines.
- **Cleanup:** removed 54 unused locale keys, genericized `call/bots.json`, and pinned `livekit-client@2.26.2` and
  `@elevenlabs/client@0.16.0`.
- **Avatar grid performance (issue #3):** memoized `avatarGrid` and kept unselected cells on their own default color
  so picking an avatar or swatch no longer re-renders all 23 still SVGs synchronously (both JS and Luau trees).
- **Only the JavaScript tree** carries the new 0.7.0 features (knowledge, bot-only skills, `.bot.json` templates,
  voice calls, and tabbed settings); the Luau tree stays at 0.6.2 + fixes per the compatibility policy and only the
  JavaScript tree was checked in the app.

## 0.6.2 - 2026-12-05

### Avatars survive the host's image cap

- **Fixed:** after Rune dev-538 every `Images.FromSvg` is tagged with the plugin's VM and the least recently used ids
  are evicted beyond **32 live images per plugin**. That cap was written for embed screenshots and silently swallowed
  avatars too, so the avatar grid in a bot's Profile went blank (only the selected cell's plate remained) and, with
  the sidebar open, the sidebar tiles, the panel header and the grid flashed as ids were evicted under each other.
  With the sidebar closed the panel alone needs 29 ids, which fits; that is why the bug only showed with it open.
- **Stills left the decoded-id path.** The grid, the still tiles and the faces are now drawn from data URLs
  (`Avatar.frame` through `ui.image` `src`): the host keeps those source-keyed, deduplicated by content hash, on a
  separate budget, so they never touch the VM cap.
- **The animated stream is bounded.** Two frames ahead instead of five, one request per step (a new state, mood, gaze
  cell or blend resets that guard so the new pose is never skipped), frames two steps old released as the step
  advances, the sidebar gaze quantized to 0.25 so the hover grid cannot multiply entries, and a hard budget of 28
  live ids released least-recently-used first in the plugin, so the host never evicts a frame still being drawn. A
  decode in flight counts as clock activity only until it settles, and expires after 1 s.

### Also in this release

- **The 12 Hz clock repaints only when there is something to animate.** `tickLive` now reports whether any bot's
  state changed and whether one is busy or waiting, and `anim` fires only then. An idle or sleeping fleet used to
  rebuild every tile twelve times a second for a still picture (6-9 ms a tick). Only the JavaScript tree was
  checked in the app; the Luau mirror carries the same edits.

- **Double click on a bot opens its panel.** One click still opens the chat. A second click on the same bot within
  0.4 s also brings the bot's panel (its settings tab beside the chat) to the front; until now the panel was only
  listed in the background. Rune reports presses only, so the double click is timed in the plugin. Both trees carry it.


## 0.6.1 - 2026-12-03

### Sidebar crash with every bot pinned

- **Fixed:** in the Pack layout, when every bot was pinned, the sidebar section raised `a node can only be placed once`
  and disappeared. The all-pinned row reused the tiles already placed in the leads row; the row is now built once,
  with the All-bots chevron added before placement.
- Both trees carry the change.

## 0.6.0 - 2026-12-03

### Linux support

Contributed by [@rh0kzy](https://github.com/rh0kzy) in #1, validated on Omarchy (Arch-based, aarch64) and Ubuntu
x86_64 with `dev/test-platform.js` (30/30). Not yet tried in the Rune app on Linux.

- **Linux is now supported alongside Windows.** Agent files and memory are written through a POSIX `sh` backend in
  `agentfile.js` / `agentfile.luau`; `configDir` honours `XDG_CONFIG_HOME` and falls back to `$HOME/.config/opencode`.
  Workspace path helpers (`same`, `isAbsolute`, `join`, `trim`) are platform-aware in both trees.
- **Pinned at startup.** `init.js` / `init.luau` read the host's App `Platform` and set the platform on both
  `AgentFile` and `Workspace` before any bot write. Hosts without the App service keep the existing PowerShell-first
  probe, so older Rune builds are unaffected.
- **Manifest and docs.** `plugin.toml` now declares `os = ["windows", "linux"]`. The READMEs, security notes and this
  changelog describe both backends and the XDG path. **Arch is the tested reference Linux distribution; other distros
  are not blocked.**
- **Unchanged:** contract `1.15`, no new dependencies, and both source trees stay behaviourally identical. Path
  confinement, symlink/reparse-point rejection, id validation and stdin-only memory payloads are preserved.
- `dev/check.sh` is a dependency-free POSIX checker: `sh dev/check.sh` runs `dev/test-platform.js` and verifies the
  platform markers and manifest in both trees.
- **Memory path on Linux.** The bot panel's memory file row joined the path with a backslash, so Linux showed
  `…/bots/<id>\MEMORY.md`. It now uses the same separator as the folder. Display only; the files were always written
  to the right place.
- Both trees carry the change; on Windows only the JavaScript tree runs in the current Rune.

## 0.5.2 - 2026-12-03

- **The way into All bots never disappears.** Every layout now keeps exactly one: in Grid the last cell is "+N" when
  bots are left out and a chevron otherwise; with every bot pinned the chevron closes the pinned row. Awake and asleep,
  The pack and Teams always show the chevron too. Before, pinning every bot hid it and left no way to unpin them.
- **Clearer pin button** in All bots: a faint outline pin while a bot is loose, a filled, strong, pressed pin while it is
  pinned. The tooltip says what a press will do ("Pin: always big in the sidebar" / "Pinned: press to unpin").
- **One row removed.** It cut bots off at the sidebar's edge and Grid covers it. A saved "One row" falls back to Awake
  and asleep.
- Both trees carry the change; only the JavaScript tree runs in the current Rune and was checked in the app.

## 0.5.1 - 2026-12-03

### Layout preview in Settings

- Settings > Bots > Sidebar now shows a **Preview** under Sidebar layout: the chosen layout at the chosen bot size,
  drawn with your bots and topped up with samples to 12 (two of them pinned when none of yours are), so the
  many-bots behaviour is visible before you have many bots. It redraws as soon as the layout or size changes.
- The preview is inert: still avatars, no press or hover, so looking at it never opens a chat or creates a session.
- The sidebar and the preview share one layout function, so they can't drift apart.
- Both trees carry the change; only the JavaScript tree runs in the current Rune and was checked in the app.

## 0.5.0 - 2026-12-03

### Grid layout and pinned bots

- **Grid**, a fifth sidebar layout: up to 3 x 3 slightly smaller tiles in order of use. A bigger fleet gives the last
  cell to "+N", which opens All bots; the section never scrolls and never grows past three rows.
- **Pin.** A pin button on each row of All bots, and a **Pinned** switch in the bot's panel, mark the bots you want big.
  Every layout shows them at full size ahead of the rest: on top of the grid, always awake in Awake and asleep, beside
  the main bot in the pack (on a row of their own when there are several), beside their leader in Teams, and fixed at
  the left of One row while the rest scrolls.
- Both trees carry the change; only the JavaScript tree runs in the current Rune and was checked in the app.

## 0.4.0 - 2026-12-03

### Three sidebar layouts

Settings > Bots > **Sidebar layout** picks how many bots share the left sidebar:

- **Awake and asleep** (default). The main bot, the bots that need you (waiting or blocked) and the ones at work stay
  full size; the rest sleep in a bunk of small, still, dimmed heads that wake under the pointer. A bot that starts
  working climbs out of the bunk on its own. Nothing scrolls; past 14 sleepers a "+N" and the chevron lead to All bots.
- **The pack.** The main bot at full size and everyone else in one stack of overlapped faces with a "+N". Pressing the
  stack spreads the pack into a full row; the chevron gathers it again.
- **Teams.** Each bot belongs to a leader, the main bot unless its panel names another (**Team**, a new row in the bot's
  panel). Every leader is a row with its squad as a small stack; pressing the stack opens the team under it.
- **One row** keeps the 0.3.0 strip.
- Both trees carry the change; only the JavaScript tree runs in the current Rune and was checked in the app.

## 0.3.0 - 2026-12-03

### Many bots

- **One line, a fixed height.** The bots read in a single row whose height does not depend on how many there are, so the
  session list below never moves. The row scrolls inside its own box (drag or Shift + wheel) instead of growing a second
  row or pushing the sessions down.
- **A chevron for the rest.** From the fourth bot on, a small chevron at the end of the row opens **All bots**: a
  searchable list with each bot's face, status and the main star, one press from its chat and also the *Switch bot*
  command. It sits after the row, so nothing spills past the section's edge.
- **No eyebrow chrome.** The count, the magnifier and the plus left the section; only the small **Bots** label stays.
  Creating a bot lives at the end of the All bots list, in Settings and in the command palette, where a rare action
  belongs.
- **Order by use.** The main bot first, then the ones opened most recently (a `recent` list in prefs), then oldest, so
  the bots you actually work with are the ones on screen.
- Both trees carry the change; only the JavaScript tree runs in the current Rune and was checked in the app. The
  Luau tree is kept for older builds.

## 0.2.1 - 2026-12-03

### Memory writes

- **Memory, agent files and the handoff write again.** Rune hands each bot record back as a data object, and its lists (memories, archive, open work, skills, history) are index-keyed rather than arrays. The JavaScript build iterated them with `for...of` and threw `for...of requires an iterable value, received a data object` at every write, so `MEMORY.md`, the archive and the agent file were never updated. The store records are now read as arrays; a reload in the Plugin Inspector shows no errors.

## 0.2.0 - 2026-12-03

### JavaScript runtime, Luau kept

- **Runs on the new Rune.** Rune replaced its Luau plugin runtime with JavaScript (Psychoscript, CommonJS) in opencode-rune #1913, which stopped the plugin from loading. Every module is now also a `.js` CommonJS module with the same names; the 23 avatar rigs were converted from their Luau tables.
- **Old Rune still works.** The `.luau` tree stays next to the `.js` one and `plugin.toml` names no entry, so each build loads its own language. Contract `1.15`; a 1.13 Luau build loads it with one warning.
- Host calls that yielded in Luau are awaited in JavaScript (creating bots, chats, routines, memory review, the `bots_*` tools). `utf8.js` stands in for `Buffer` and `performance`, which Psychoscript lacks.

### Chat

- **A press starts the chat.** Clicking a bot that has no chat yet no longer only lists its settings: the plugin creates the chat, names it after the bot and opens it, as the panel's Start chat button already did. A second press while the first chat is being made joins the one in flight, so a double click cannot make two. Both trees (JS and Luau) behave the same.

### Context, open work and handoff

- **Context, not guesswork.** The bot settings show how full the chat is as used / limit tokens and a percentage, read from the session's own usage. Without a report the panel says the size is unknown rather than inventing a number.
- **Compact now, and on its own.** A row summarises the older part of the chat on demand; the plugin also compacts when the window reaches about 65 per cent and the session is idle, so a long task does not fail halfway through.
- **Routines in a subagent.** A routine can run in the bot's chat or in a subagent, so its work stays out of the transcript. New routines default to a subagent; routines created before this option keep their chat (`RoutineMeta.runIn`).
- **Open work.** A checklist per bot (`openWork`, 20 items) is added to the prompt as `## Open work` when it has items and written to `topics/open-work.md`, so it survives a new conversation. The bot settings add, tick and delete tasks.
- **Handoff.** Starting a new conversation stores a handoff (`handoff`, capped at 4 KB) and writes `topics/handoff.md`; the agent prompt carries a `## Handoff` pointer with the date instead of a copy of the old transcript. Memory is never cleared.
- **Complete memory writes.** The writer deletes and rewrites every topic file, so `writePack` now includes `handoff.md` and `open-work.md` on every write, along with the existing topic files.
- i18n 288/288 in both locales.

## 0.1.0 — 2026-12-01

First public release: persistent bots with one continuous chat each, animated avatars, routines, per-bot memory, sidebar tiles, a per-bot settings panel and the main bot's `bots_*` tools.

### Review round 01 — security and robustness

- **C1** Validate bot ids before any PowerShell file operation, confine paths to the bot's own folder and remove only known files instead of a recursive delete.
- **C2** Create a replacement routine before deleting the old one, so a failed create no longer loses the routine; undo the new one if the delete fails.
- **C3** Normalize incomplete bot records on load and add defensive defaults for missing `createdAt`, `avatarId` and `color` in the sidebar, panel and Settings.
- **A2** Strip `<remember ...>` tags with or without attributes, in any case, from bot-to-bot replies.
- **A3** Reject `bots_ask` calls from sessions that are not bots.
- **A6** Remove a bot's routines when the bot is deleted.
- **A7** Ask for confirmation before deleting a routine.
- **A8 / M8** Quote the model in the agent frontmatter and keep bot names on one line, so values cannot inject new fields into the prompt.
- **A9** Check for collisions with existing OpenCode agents before creating a bot.
- **M1** Serialize file writes so startup, saves and main-bot changes cannot interleave.
- **M2** Pause the 12 Hz avatar animation while the window does not have focus.
- **M4** Mark the selected avatar with a visible border and report it as selected to assistive technology.
- **M5** Use a localized separator in routine and activity details.
- **B1 / B2** Declare Windows-only support in the manifest and add a user README and this changelog.

### Review round 02 — invisible memory

- **A1** A bot now saves what it learns as a hidden HTML comment (`<!-- remember topic: fact -->`) at the end of its reply; the chat no longer shows the note. Replies that still carry the old `<remember topic="…">` tag are read, and bot-to-bot replies strip both formats.
- **A5** Memories are learned only from the user's own messages. A reply to another bot or to a routine no longer teaches, and routines store a `[Routine: name]` marker in their prompt (hidden in the editor) so their turns are not mistaken for the user.
- The memory help text in the panel no longer names the tag, so the feature stays invisible in the UI.

### Before 0.1.0 — data and privacy

- **M10** Send the memory files over stdin instead of the Windows environment, so a bot with many topics no longer stops saving its memory silently at the ~32 KB environment cap.
- **M9** Recognise more secrets before saving a memory: Google, GitLab, npm, PyPI, Stripe and webhook keys, and short numeric secrets such as a PIN, CVV, SSN, DNI or card number.
- **Base prompt** A bot created before bases existed (or an adopted agent without one) now inherits **Build** instead of starting at "## Your memory"; new editable bots default to Build too.

### Review round 03 — independent Cursor (Grok) pass

- **Memory window:** the review reads the newest 100 messages (was 20), so a long turn cannot push the user message that started it out of the window and lose the fact.
- **Read-only and Plan:** deny the `task` tool (a subagent runs with its own permissions) and stop promising plan files that a read-only bot cannot write.
- **File safety:** reject a bot folder or `topics/` that is a reparse point (junction) and check every file before deleting it, so a junction cannot redirect a memory wipe.
