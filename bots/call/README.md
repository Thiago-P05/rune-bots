# rune-call web (standalone, ready to integrate into rune-bots)

Voice calls with a real Rune bot, from the browser or from inside Rune. Run it standalone:

1. Copy `bots/call/.env.example` to `bots/call/.env` and fill the keys of the providers you want (see the table below).
2. `node bots/call/server.mjs` — then open http://127.0.0.1:8787/ in Chrome or Edge, press 📞 and allow the microphone.
3. Tests (no keys needed): `node --test bots/call/test/*.test.mjs`.

Keys can also be saved at runtime from Rune › Settings › Bots › Voice Calls; the server writes `bots/call/.env` and applies them in-process. No key is ever sent to the page.

## Voice providers

| Provider | Env vars | Tunnel needed? | Notes |
| --- | --- | --- | --- |
| **Fish Audio** (default) | `FISH_API_KEY` + `FISH_AGENT_ID` | No — Client Tools | Fish Voice Agents: voice cloning, own turn-taking; `client_tool.call` over LiveKit |
| **OpenAI** (Realtime & GPT-Live) | `OPENAI_API_KEY` | No — Client Tools | WebRTC; native `think_with_opencode` / `end_call` tools |
| **ElevenLabs** (Agents) | `ELEVENLABS_API_KEY` + `ELEVENLABS_AGENT_ID` | No — Client Tools | High-quality multilingual voices; `clientTools.think_with_opencode` on the WebRTC session |
| **Grok / xAI** | `XAI_API_KEY` | No — Client Tools | WebSocket voice agent, 5 built-in xAI voices |

All four are **zero-tunnel**: the browser is the tool host. The provider asks the page to run `think_with_opencode` over
its own real-time channel, the page posts to the loopback server and the answer goes back the same way. No public URL
and no exposed port — only the provider key.

The page asks `/api/providers` which providers are configured and hides the rest. Whatever the voice provider, the bot can think with its own OpenCode model: `think_with_opencode` runs the bot's real agent and posts the long answer in the call chat.

`/api/test/{fish,openai,elevenlabs,grok}` answers whether one provider is usable without placing a call.

## Files

- `server.mjs`: loopback page + API (key never reaches the page; `Host` + `x-rune-call: 1` checks).
- `lib/`: `fish`, `openai`, `elevenlabs` and `grok` adapters, `think` (the bot's brain), `ocserve` (private `opencode serve`), `runebots`, `persona`, `settings` and `config`.
- `public/`: `app.mjs` plus one client per provider (`callclient.mjs` for Fish over LiveKit, `openai-provider.mjs`, `elevenlabs-provider.mjs`, `grok-provider.mjs`), the avatar renderer, the spectrum and the narrow phone UI.
- `bots.json`: one entry per bot `{id,name,emoji,agentId?}`; a missing `agentId` falls back to `FISH_AGENT_ID`.
- `agents.mjs` (Fish CLI: `use`, `publish`, `clone`) and `elevenlabs-agent.mjs` (create or update the ElevenLabs agent).

Ports: `8787` page + API (loopback only, never expose) and `4578` for the private `opencode serve`.

## Docs

- [Agent Setup Guide](AGENT_SETUP_GUIDE.md) · [Guía de configuración (Español)](AGENT_SETUP_GUIDE.es.md)
- [Fish Audio step by step (English)](GUIDE.md) · [Guía paso a paso de Fish Audio (Español)](GUIA.md)
- [Implementation notes](IMPLEMENTATION.md) · [Phone UI design](DESIGN.md)

Integration into rune-bots (later): `plugin.js` spawns `server.mjs` (Process.Spawn) on a free port, passing only the ports —
provider keys stay in `bots/call/.env` and the server loads them itself. Bot records replace `bots.json`, and the page opens
in Rune's browser pane with the system browser as fallback.
