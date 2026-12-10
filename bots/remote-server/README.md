# bots-remote companion (optional, for a VPS-hosted OpenCode)

Remote mode for the Bots plugin: the Rune UI stays on the desktop, but bot
agent files, memory and workspaces are written on the machine that hosts the
connected OpenCode server (your VPS), through this small companion.

## Run it on the VPS

Node 18+, zero dependencies. It writes under the same config dir the VPS
OpenCode server reads (pass `BOTS_CONFIG_DIR` if your serve uses a different
one).

```sh
TOKEN=$(openssl rand -hex 32)   # save it for the Rune setting below
BOTS_REMOTE_TOKEN=$TOKEN BOTS_OPENCODE_URL=http://127.0.0.1:4096 BOTS_OPENCODE_PASSWORD=<serve-password-if-any> node bots-remote-server.mjs
```

Loopback only by default (`127.0.0.1:8789`). Do not expose it directly:
reach it through an SSH tunnel from the desktop that runs Rune:

```powershell
ssh -L 8789:127.0.0.1:8789 user@your-vps
```

## Direct over Tailscale (no SSH tunnel)

If the desktop and the VPS already share a tailnet (e.g. Rune reaches the VPS
OpenCode server over Tailscale), the tunnel is unnecessary: bind the companion
to the VPS Tailscale IPv4 and use that as the URL in Rune. Traffic is already
WireGuard-encrypted; the token is still required. Never expose this port with
Tailscale Funnel (that makes it public internet-facing).

```sh
BOTS_REMOTE_HOST=100.x.x.x BOTS_REMOTE_TOKEN=$TOKEN node bots-remote-server.mjs
```

URL in Rune: `http://100.x.x.x:8789` (or the server MagicDNS name). If a host
firewall is in the way, allow the port on the `tailscale0` interface only.

## Configure Rune

Settings > Bots > **Bots server (remote)**: URL `http://127.0.0.1:8789` and the
same token, then save. Leave the URL empty to go back to local files.
Creating a bot then writes its agent file, memory and workspace folder on the
VPS, and its chat session is created by the connected server there; the sidebar,
avatars and panel stay in Rune as usual.

## Security

- The token (header `x-bots-token`, compared in constant time) is the only auth
  and travels in cleartext: loopback + SSH tunnel, or your own TLS termination.
- Every path is confined to its base (agents, bots memory, knowledge, skills,
  and workspaces under the server home) and symlinks/reparse points are
  rejected, mirroring the local shell backends.
- Env: `BOTS_REMOTE_TOKEN` (required), `BOTS_REMOTE_HOST`, `BOTS_REMOTE_PORT`,
  `BOTS_HOME`, `BOTS_CONFIG_DIR`, `BOTS_ROOT` (default `$HOME/OpenCode Bots`),
  `BOTS_OPENCODE_URL` (the local serve URL to proxy plugin server calls to;
  `/health` reports it as `openCodeUrl`) and `BOTS_OPENCODE_PASSWORD` (the
  serve password, if any — it stays on this machine, never reaches Rune).

## Scope of the MVP

- Remote: bot write/remove (memory + agent file), knowledge read/write/remove,
  bot skills, workspace ensure/default root. Knowledge import reads the picked
  files on the desktop and uploads their contents; template export/import stay
  local dialogs on the desktop.
- JavaScript tree only (the tree this host loads); the Luau tree stays local.
- If the tunnel is down, writes fail as unreachable and nothing is cached:
  retry once the tunnel is back.
