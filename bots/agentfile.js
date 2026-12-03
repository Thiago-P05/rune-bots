const Utf8 = require("./utf8");
// Writes a bot's files: its agent file (~/.config/opencode/agents/<agent>.md, which OpenCode reloads on change) and
// its memory (~/.config/opencode/bots/<agent>/MEMORY.md, topics/*.md and archive.md). The BotRecord is the source
// of truth; the files are regenerated from it. The write goes through the Process service (PowerShell, content as
// base64 over stdin; only the bot id travels in the environment):
// Rune's Server requests carry JSON only, so the server's file API cannot take raw bytes. Windows is the MVP target.
//
// Process.RunAsync returns a Promise here, so home, write and remove are async (the Luau versions yielded).
// memoryDir never yields: render code calls it.

const Model = require("./model");

const F = {};

let home = undefined;

// An agent id safe to use as one path segment below: 1-64 chars of letters, digits, "_", "-" and ".", starting with a
// letter or digit (so never "." or "..") and with no separators. Adopted agents may use capitals or dots; adopted or
// hand-edited records may carry anything, so every entry point checks it.
function validAgentId(id) {
  if (typeof id !== "string" || id.length < 1 || id.length > 64) {
    return false;
  }
  return /^[A-Za-z0-9][A-Za-z0-9_.\-]*$/.test(id);
}

// Every destination is resolved and checked against its base: anything outside it throws instead of being written or
// deleted. The id and the contents still travel by environment/stdin, never interpolated into the script.
const CHECK = "function Check($base, $p) { $root = [IO.Path]::GetFullPath($base) + [IO.Path]::DirectorySeparatorChar; "
  + "$full = [IO.Path]::GetFullPath($p); "
  + "if ($full.Length -le $root.Length -or -not $full.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) { "
  + "throw ('path outside base: ' + $full) }; return $full }; ";

const WRITE = "$ErrorActionPreference = 'Stop'; "
  + "$c = Join-Path $env:USERPROFILE '.config\\opencode'; "
  + "$a = Join-Path $c 'agents'; "
  + "$bots = Join-Path $c 'bots'; "
  + CHECK
  + "$m = Check $bots (Join-Path $bots $env:BOT_ID); "
  + "$topics = Check $bots (Join-Path $m 'topics'); "
  + "$mem = Check $bots (Join-Path $m 'MEMORY.md'); "
  + "$archive = Check $bots (Join-Path $m 'archive.md'); "
  + "foreach ($d in @($m, $topics)) { if (Test-Path -LiteralPath $d) { if (((Get-Item -LiteralPath $d).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw ('reparse point: ' + $d) } } }; "
  + "New-Item -ItemType Directory -Force -Path $a, $topics | Out-Null; "
  + "$pack = [Console]::In.ReadToEnd(); "
  + "$memB64 = $null; $archB64 = $null; $topicLines = @(); "
  + "foreach ($line in ($pack -split \"`n\")) { "
  + "$f = $line -split \"`t\", 3; "
  + "if ($f.Count -eq 2 -and $f[0] -eq 'MEM') { $memB64 = $f[1] } "
  + "elseif ($f.Count -eq 2 -and $f[0] -eq 'ARCHIVE') { $archB64 = $f[1] } "
  + "elseif ($f.Count -eq 3 -and $f[0] -eq 'TOPIC') { $topicLines += ,$f } }; "
  + "if (-not $memB64 -or -not $archB64) { throw 'missing memory payload' }; "
  + "[IO.File]::WriteAllBytes($mem, [Convert]::FromBase64String($memB64)); "
  + "[IO.File]::WriteAllBytes($archive, [Convert]::FromBase64String($archB64)); "
  + "Get-ChildItem -LiteralPath $topics -Filter *.md -File -ErrorAction SilentlyContinue | ForEach-Object { $f = Check $topics $_.FullName; Remove-Item -LiteralPath $f -Force }; "
  + "foreach ($f in $topicLines) { $file = Check $bots (Join-Path $topics $f[1]); [IO.File]::WriteAllBytes($file, [Convert]::FromBase64String($f[2])) }";

const WRITE_AGENT = "$ErrorActionPreference = 'Stop'; "
  + "$c = Join-Path $env:USERPROFILE '.config/opencode'; "
  + "$a = Join-Path $c 'agents'; "
  + CHECK
  + "New-Item -ItemType Directory -Force -Path $a | Out-Null; "
  + "$file = Check $a (Join-Path $a ($env:BOT_ID + '.md')); "
  + "$b64 = [Console]::In.ReadToEnd(); "
  + "[IO.File]::WriteAllBytes($file, [Convert]::FromBase64String($b64))";

// Only the files this plugin writes: MEMORY.md, archive.md and topics/*.md. The folders go only if they end empty.
const REMOVE = "$ErrorActionPreference = 'Stop'; "
  + "$c = Join-Path $env:USERPROFILE '.config\\opencode'; "
  + "$agents = Join-Path $c 'agents'; "
  + "$bots = Join-Path $c 'bots'; "
  + CHECK
  + "$agent = Check $agents (Join-Path $agents ($env:BOT_ID + '.md')); "
  + "Remove-Item -LiteralPath $agent -Force -ErrorAction SilentlyContinue; "
  + "$m = Check $bots (Join-Path $bots $env:BOT_ID); "
  + "$topics = Check $m (Join-Path $m 'topics'); "
  + "foreach ($d in @($m, $topics)) { if (Test-Path -LiteralPath $d) { if (((Get-Item -LiteralPath $d).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw ('reparse point: ' + $d) } } }; "
  + "foreach ($f in @((Join-Path $m 'MEMORY.md'), (Join-Path $m 'archive.md'))) { $f = Check $m $f; Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }; "
  + "if (Test-Path -LiteralPath $topics) { Get-ChildItem -LiteralPath $topics -Filter *.md -File -ErrorAction SilentlyContinue | ForEach-Object { $f = Check $topics $_.FullName; Remove-Item -LiteralPath $f -Force }; "
  + "if (-not (Get-ChildItem -LiteralPath $topics -Force -ErrorAction SilentlyContinue)) { Remove-Item -LiteralPath $topics -Force -ErrorAction SilentlyContinue } }; "
  + "if (-not (Get-ChildItem -LiteralPath $m -Force -ErrorAction SilentlyContinue)) { Remove-Item -LiteralPath $m -Force -ErrorAction SilentlyContinue }";

// Returns [reason, stdout]: reason is undefined when the process succeeded.
async function run(process, script, env) {
  const out = await process.RunAsync({
    program: "powershell",
    args: ["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command", script],
    env,
    timeout: 20,
  });
  if (out.ok) {
    return [undefined, out.stdout];
  }
  let reason = out.error;
  if (reason == null || reason === "") {
    reason = out.stderr.slice(0, 200);
  }
  return [reason, ""];
}

async function runStdin(process, script, env, input) {
  const out = await process.RunAsync({
    program: "powershell",
    args: ["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command", script],
    env,
    stdin: input,
    timeout: 30,
  });
  if (out.ok) {
    return [undefined, out.stdout];
  }
  let reason = out.error;
  if (reason == null || reason === "") {
    reason = out.stderr.slice(0, 200);
  }
  return [reason, ""];
}

// The user's home folder, once.
F.home = async function homeFolder(process) {
  if (home == null) {
    const [err, text] = await run(process, "[Console]::Out.Write($env:USERPROFILE)", {});
    home = err == null ? Model.trim(text) : "";
  }
  return home;
};

// Never yields: render code calls it. F.home must have run once (init does it in a task).
F.memoryDir = function memoryDir(_process, agentId) {
  // An invalid id never maps to the shared bots folder: that path is granted to the agent in its prompt rules.
  const segment = validAgentId(agentId) ? agentId : "_invalid";
  const base = home ?? "";
  if (base === "") {
    return "~/.config/opencode/bots/" + segment;
  }
  return base + "\\.config\\opencode\\bots\\" + segment;
};

// Writes MEMORY.md for every bot, and the agent file for bots the plugin owns.
// Returns the error text, or undefined when everything was written.
F.write = async function write(process, bot, main) {
  if (!validAgentId(bot.agentId)) {
    return "invalid agent id";
  }
  await F.home(process);
  const env = { BOT_ID: bot.agentId };
  const [err] = await runStdin(process, WRITE, env, Model.writePack(bot));
  if (err != null) {
    return err;
  }
  if (bot.owned === true) {
    const text = Model.agentMarkdown(bot, F.memoryDir(process, bot.agentId), main);
    if (Utf8.byteLength(text) > 512000) {
      return "agent prompt is too large";
    }
    const [agentErr] = await runStdin(process, WRITE_AGENT, { BOT_ID: bot.agentId }, Model.base64(text));
    return agentErr;
  }
  return undefined;
};

F.remove = async function remove(process, agentId) {
  if (!validAgentId(agentId)) {
    return "invalid agent id";
  }
  const [err] = await run(process, REMOVE, { BOT_ID: agentId });
  return err;
};

module.exports = F;
