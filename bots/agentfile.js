const Utf8 = require("./utf8");
// Writes a bot's files: its agent file (~/.config/opencode/agents/<agent>.md, which OpenCode reloads on change) and
// its memory (~/.config/opencode/bots/<agent>/MEMORY.md, topics/*.md and archive.md). The BotRecord is the source
// of truth; the files are regenerated from it. The write goes through the Process service (content as base64 over
// stdin; the bot id and config folder travel in the environment): Rune's Server requests carry JSON only, so the
// server's file API cannot take raw bytes. Windows uses PowerShell; Linux uses sh and coreutils.
//
// Process.RunAsync returns a Promise here, so home, write and remove are async (the Luau versions yielded).
// memoryDir never yields: render code calls it.

const Model = require("./model");

const F = {};

let home = undefined;
// Selected once, either by the host platform service through F.setPlatform or by the PowerShell probe below.
let platform = undefined;
// The resolved config folder for F.memoryDir, which cannot yield.
let configRoot = undefined;

const HOME_WINDOWS = "[Console]::Out.Write($env:USERPROFILE)";
const POSIX_HOME = "printf '%s' \"$HOME\"";
const POSIX_CONFIG = "printf '%s' \"${XDG_CONFIG_HOME:-$HOME/.config}/opencode\"";

// The POSIX scripts read the id and the config folder from the environment; ids, topic names and file contents are
// never interpolated into a script. The payload comes in on stdin, one tab-separated line per file.
const POSIX_GUARD = "set -eu; "
  + "id=$BOT_ID; "
  + "case \"$id\" in ''|.*|*/*|*[!A-Za-z0-9_.-]*) echo 'invalid agent id' >&2; exit 1 ;; esac; "
  + "base=$CONFIG_DIR; bots=$base/bots; agents=$base/agents; "
  + "case \"$bots/$id\" in \"$bots\"/*) : ;; *) echo 'path outside base' >&2; exit 1 ;; esac; ";

const POSIX_WRITE = POSIX_GUARD
  + "dir=$bots/$id; topics=$dir/topics; memB64=; archB64=; topicsPack=; mem=0; arch=0; tab=$(printf '\\t'); nl='\n'; "
  + "while IFS=\"$tab\" read -r kind name data || [ -n \"$kind\" ]; do "
  + "case \"$kind\" in "
  + "MEM) memB64=\"$name\"; mem=1 ;; "
  + "ARCHIVE) archB64=\"$name\"; arch=1 ;; "
  + "TOPIC) case \"$name\" in ''|.*|*/*|*[!A-Za-z0-9_.-]*) echo 'invalid topic file' >&2; exit 1 ;; esac; "
  + "topicsPack=\"$topicsPack$kind$tab$name$tab$data$nl\" ;; "
  + "*) echo 'unknown payload line' >&2; exit 1 ;; "
  + "esac; "
  + "done; "
  + "[ \"$mem\" -eq 1 ] && [ \"$arch\" -eq 1 ] || { echo 'missing memory payload' >&2; exit 1; }; "
  + "for d in \"$bots\" \"$dir\" \"$topics\"; do if [ -L \"$d\" ]; then echo 'reparse point: '\"$d\" >&2; exit 1; fi; done; "
  + "mkdir -p \"$topics\"; "
  + "for d in \"$dir\" \"$topics\"; do if [ -L \"$d\" ]; then echo 'reparse point: '\"$d\" >&2; exit 1; fi; done; "
  + "printf '%s' \"$memB64\" | base64 -d > \"$dir/MEMORY.md\"; "
  + "printf '%s' \"$archB64\" | base64 -d > \"$dir/archive.md\"; "
  + "rm -f \"$topics\"/*.md; "
  + "if [ -n \"$topicsPack\" ]; then "
  + "printf '%s' \"$topicsPack\" | while IFS=\"$tab\" read -r kind name data || [ -n \"$kind\" ]; do "
  + "printf '%s' \"$data\" | base64 -d > \"$topics/$name\"; "
  + "done || { echo 'topic write failed' >&2; exit 1; }; "
  + "fi";

const POSIX_WRITE_AGENT = POSIX_GUARD
  + "if [ -L \"$agents\" ]; then echo 'reparse point: '\"$agents\" >&2; exit 1; fi; "
  + "case \"$agents/$id.md\" in \"$agents\"/*) : ;; *) echo 'path outside base' >&2; exit 1 ;; esac; "
  + "mkdir -p \"$agents\"; "
  + "IFS= read -r b64 || [ -n \"$b64\" ]; "
  + "printf '%s' \"$b64\" | base64 -d > \"$agents/$id.md\"";

const POSIX_REMOVE = POSIX_GUARD
  + "dir=$bots/$id; topics=$dir/topics; "
  + "for d in \"$bots\" \"$agents\" \"$dir\" \"$topics\"; do if [ -L \"$d\" ]; then echo 'reparse point: '\"$d\" >&2; exit 1; fi; done; "
  + "case \"$agents/$id.md\" in \"$agents\"/*) : ;; *) echo 'path outside base' >&2; exit 1 ;; esac; "
  + "rm -f \"$agents/$id.md\" \"$dir/MEMORY.md\" \"$dir/archive.md\"; "
  + "if [ -d \"$topics\" ]; then rm -f \"$topics\"/*.md; rmdir \"$topics\" 2>/dev/null || :; fi; "
  + "rmdir \"$dir\" 2>/dev/null || :";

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

// Unknown values are ignored: callers pass the host's platform string, which may be "macos" or "web".
F.setPlatform = function setPlatform(value) {
  if (value === "windows" || value === "linux") {
    platform = value;
  }
};

// PowerShell works on Windows even where Git Bash is installed, so it stays the probe. It is also installed on many
// Linux hosts, so the script checks $env:OS and exits non-zero there; a successful launch alone no longer means Windows.
F.platform = async function detectPlatform(process) {
  if (platform == null) {
    const out = await process.RunAsync({
      program: "powershell",
      args: ["-NoProfile", "-NonInteractive", "-Command", "exit [int]($env:OS -ne 'Windows_NT')"],
      timeout: 20,
    });
    platform = out.ok ? "windows" : "linux";
  }
  return platform;
};

// Returns [reason, stdout]: reason is undefined when the process succeeded.
async function run(process, script, env) {
  const spec = (await F.platform(process)) === "windows"
    ? {
        program: "powershell",
        args: ["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command", script],
        env,
        timeout: 20,
      }
    : { program: "sh", args: ["-c", script], env, timeout: 20 };
  const out = await process.RunAsync(spec);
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
  const spec = (await F.platform(process)) === "windows"
    ? {
        program: "powershell",
        args: ["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command", script],
        env,
        stdin: input,
        timeout: 30,
      }
    : { program: "sh", args: ["-c", script], env, stdin: input, timeout: 30 };
  const out = await process.RunAsync(spec);
  if (out.ok) {
    return [undefined, out.stdout];
  }
  let reason = out.error;
  if (reason == null || reason === "") {
    reason = out.stderr.slice(0, 200);
  }
  return [reason, ""];
}

// The user's config folder. F.home also fills configRoot so the synchronous memoryDir sees the XDG override.
F.configDir = async function configDir(process) {
  if ((await F.platform(process)) === "windows") {
    if (home === "") {
      return "~/.config/opencode";
    }
    configRoot = (await F.home(process)) + "\\.config\\opencode";
    return configRoot;
  }
  const [err, text] = await run(process, POSIX_CONFIG, {});
  if (err != null || text === "") {
    // Display text only: configRoot stays unset, so no POSIX script receives a literal "~" as CONFIG_DIR.
    return "~/.config/opencode";
  }
  configRoot = text;
  return configRoot;
};

// The user's home folder, once.
F.home = async function homeFolder(process) {
  if (home == null) {
    const isWindows = (await F.platform(process)) === "windows";
    const [err, text] = await run(process, isWindows ? HOME_WINDOWS : POSIX_HOME, {});
    home = err == null ? Model.trim(text) : "";
    if (isWindows && home !== "") {
      configRoot = home + "\\.config\\opencode";
    } else if (!isWindows) {
      await F.configDir(process);
    }
  }
  return home;
};

// Never yields: render code calls it. F.home must have run once (init does it in a task).
F.memoryDir = function memoryDir(_process, agentId) {
  // An invalid id never maps to the shared bots folder: that path is granted to the agent in its prompt rules.
  const segment = validAgentId(agentId) ? agentId : "_invalid";
  const base = configRoot ?? "";
  if (base === "") {
    return "~/.config/opencode/bots/" + segment;
  }
  const sep = base.includes("\\") ? "\\" : "/";
  return base + sep + "bots" + sep + segment;
};

// Writes MEMORY.md for every bot, and the agent file for bots the plugin owns.
// Returns the error text, or undefined when everything was written.
F.write = async function write(process, bot, main) {
  if (!validAgentId(bot.agentId)) {
    return "invalid agent id";
  }
  await F.home(process);
  const isWindows = (await F.platform(process)) === "windows";
  const env = { BOT_ID: bot.agentId };
  if (!isWindows) {
    await F.configDir(process);
    if (configRoot == null || configRoot === "") {
      return "no config folder";
    }
    env.CONFIG_DIR = configRoot;
  }
  const [err] = await runStdin(process, isWindows ? WRITE : POSIX_WRITE, env, Model.writePack(bot));
  if (err != null) {
    return err;
  }
  if (bot.owned === true) {
    const text = Model.agentMarkdown(bot, F.memoryDir(process, bot.agentId), main);
    if (Utf8.byteLength(text) > 512000) {
      return "agent prompt is too large";
    }
    const [agentErr] = await runStdin(process, isWindows ? WRITE_AGENT : POSIX_WRITE_AGENT, env, Model.base64(text));
    return agentErr;
  }
  return undefined;
};

F.remove = async function remove(process, agentId) {
  if (!validAgentId(agentId)) {
    return "invalid agent id";
  }
  const isWindows = (await F.platform(process)) === "windows";
  const env = { BOT_ID: agentId };
  if (!isWindows) {
    await F.configDir(process);
    if (configRoot == null || configRoot === "") {
      return "no config folder";
    }
    env.CONFIG_DIR = configRoot;
  }
  const [err] = await run(process, isWindows ? REMOVE : POSIX_REMOVE, env);
  return err;
};

module.exports = F;
