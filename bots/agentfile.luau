--!strict
-- Writes a bot's files: its agent file (~/.config/opencode/agents/<agent>.md, which OpenCode reloads on change) and
-- its memory (~/.config/opencode/bots/<agent>/MEMORY.md, topics/*.md and archive.md). The BotRecord is the source
-- of truth; the files are regenerated from it. The write goes through the Process service (content as base64 over
-- stdin; the bot id and config folder travel in the environment):
-- Rune's Server requests carry JSON only, so the server's file API cannot take raw bytes. Windows uses PowerShell;
-- Linux uses sh and coreutils.
--
-- Process.RunAsync yields here, so home, platform, configDir, write and remove yield; memoryDir never does, because
-- render code calls it.

local Model = require("./model")

local F = {}

local home: string? = nil
-- Selected once, either by the host platform service through F.setPlatform or by the PowerShell probe below.
local platform: string? = nil
-- The resolved config folder for F.memoryDir, which cannot yield.
local configRoot: string? = nil

local HOME_WINDOWS = "[Console]::Out.Write($env:USERPROFILE)"
local POSIX_HOME = "printf '%s' \"$HOME\""
local POSIX_CONFIG = "printf '%s' \"${XDG_CONFIG_HOME:-$HOME/.config}/opencode\""

-- The POSIX scripts read the id and the config folder from the environment; ids, topic names and file contents are
-- never interpolated into a script. The payload comes in on stdin, one tab-separated line per file.
local POSIX_GUARD = "set -eu; "
	.. "id=$BOT_ID; "
	.. "case \"$id\" in ''|.*|*/*|*[!A-Za-z0-9_.-]*) echo 'invalid agent id' >&2; exit 1 ;; esac; "
	.. "base=$CONFIG_DIR; bots=$base/bots; agents=$base/agents; "
	.. "case \"$bots/$id\" in \"$bots\"/*) : ;; *) echo 'path outside base' >&2; exit 1 ;; esac; "

local POSIX_WRITE = POSIX_GUARD
	.. "dir=$bots/$id; topics=$dir/topics; memB64=; archB64=; topicsPack=; mem=0; arch=0; tab=$(printf '\\t'); nl='\n'; "
	.. "while IFS=\"$tab\" read -r kind name data || [ -n \"$kind\" ]; do "
	.. "case \"$kind\" in "
	.. "MEM) memB64=\"$name\"; mem=1 ;; "
	.. "ARCHIVE) archB64=\"$name\"; arch=1 ;; "
	.. "TOPIC) case \"$name\" in ''|.*|*/*|*[!A-Za-z0-9_.-]*) echo 'invalid topic file' >&2; exit 1 ;; esac; "
	.. "topicsPack=\"$topicsPack$kind$tab$name$tab$data$nl\" ;; "
	.. "*) echo 'unknown payload line' >&2; exit 1 ;; "
	.. "esac; "
	.. "done; "
	.. "[ \"$mem\" -eq 1 ] && [ \"$arch\" -eq 1 ] || { echo 'missing memory payload' >&2; exit 1; }; "
	.. "for d in \"$bots\" \"$dir\" \"$topics\"; do if [ -L \"$d\" ]; then echo 'reparse point: '\"$d\" >&2; exit 1; fi; done; "
	.. "mkdir -p \"$topics\"; "
	.. "for d in \"$dir\" \"$topics\"; do if [ -L \"$d\" ]; then echo 'reparse point: '\"$d\" >&2; exit 1; fi; done; "
	.. "printf '%s' \"$memB64\" | base64 -d > \"$dir/MEMORY.md\"; "
	.. "printf '%s' \"$archB64\" | base64 -d > \"$dir/archive.md\"; "
	.. "rm -f \"$topics\"/*.md; "
	.. "if [ -n \"$topicsPack\" ]; then "
	.. "printf '%s' \"$topicsPack\" | while IFS=\"$tab\" read -r kind name data || [ -n \"$kind\" ]; do "
	.. "printf '%s' \"$data\" | base64 -d > \"$topics/$name\"; "
	.. "done || { echo 'topic write failed' >&2; exit 1; }; "
	.. "fi"

local POSIX_WRITE_AGENT = POSIX_GUARD
	.. "if [ -L \"$agents\" ]; then echo 'reparse point: '\"$agents\" >&2; exit 1; fi; "
	.. "case \"$agents/$id.md\" in \"$agents\"/*) : ;; *) echo 'path outside base' >&2; exit 1 ;; esac; "
	.. "mkdir -p \"$agents\"; "
	.. "IFS= read -r b64 || [ -n \"$b64\" ]; "
	.. "printf '%s' \"$b64\" | base64 -d > \"$agents/$id.md\""

local POSIX_REMOVE = POSIX_GUARD
	.. "dir=$bots/$id; topics=$dir/topics; "
	.. "for d in \"$bots\" \"$agents\" \"$dir\" \"$topics\"; do if [ -L \"$d\" ]; then echo 'reparse point: '\"$d\" >&2; exit 1; fi; done; "
	.. "case \"$agents/$id.md\" in \"$agents\"/*) : ;; *) echo 'path outside base' >&2; exit 1 ;; esac; "
	.. "rm -f \"$agents/$id.md\" \"$dir/MEMORY.md\" \"$dir/archive.md\"; "
	.. "if [ -d \"$topics\" ]; then rm -f \"$topics\"/*.md; rmdir \"$topics\" 2>/dev/null || :; fi; "
	.. "rmdir \"$dir\" 2>/dev/null || :"

-- An agent id safe to use as one path segment below: 1-64 chars of letters, digits, "_", "-" and ".", starting with a
-- letter or digit (so never "." or "..") and with no separators. Adopted agents may use capitals or dots; adopted or
-- hand-edited records may carry anything, so every entry point checks it.
local function validAgentId(id: string): boolean
	if type(id) ~= "string" or #id < 1 or #id > 64 then
		return false
	end
	return string.match(id, "^[%w][%w_%.%-]*$") ~= nil
end

-- Every destination is resolved and checked against its base: anything outside it throws instead of being written or
-- deleted. The id and the contents still travel by environment/stdin, never interpolated into the script.
local CHECK = "function Check($base, $p) { $root = [IO.Path]::GetFullPath($base) + [IO.Path]::DirectorySeparatorChar; "
	.. "$full = [IO.Path]::GetFullPath($p); "
	.. "if ($full.Length -le $root.Length -or -not $full.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) { "
	.. "throw ('path outside base: ' + $full) }; return $full }; "

local WRITE = "$ErrorActionPreference = 'Stop'; "
	.. "$c = Join-Path $env:USERPROFILE '.config\\opencode'; "
	.. "$a = Join-Path $c 'agents'; "
	.. "$bots = Join-Path $c 'bots'; "
	.. CHECK
	.. "$m = Check $bots (Join-Path $bots $env:BOT_ID); "
	.. "$topics = Check $bots (Join-Path $m 'topics'); "
	.. "$mem = Check $bots (Join-Path $m 'MEMORY.md'); "
	.. "$archive = Check $bots (Join-Path $m 'archive.md'); "
	.. "foreach ($d in @($m, $topics)) { if (Test-Path -LiteralPath $d) { if (((Get-Item -LiteralPath $d).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw ('reparse point: ' + $d) } } }; "
	.. "New-Item -ItemType Directory -Force -Path $a, $topics | Out-Null; "
	.. "$pack = [Console]::In.ReadToEnd(); "
	.. "$memB64 = $null; $archB64 = $null; $topicLines = @(); "
	.. "foreach ($line in ($pack -split \"`n\")) { "
	.. "$f = $line -split \"`t\", 3; "
	.. "if ($f.Count -eq 2 -and $f[0] -eq 'MEM') { $memB64 = $f[1] } "
	.. "elseif ($f.Count -eq 2 -and $f[0] -eq 'ARCHIVE') { $archB64 = $f[1] } "
	.. "elseif ($f.Count -eq 3 -and $f[0] -eq 'TOPIC') { $topicLines += ,$f } }; "
	.. "if (-not $memB64 -or -not $archB64) { throw 'missing memory payload' }; "
	.. "[IO.File]::WriteAllBytes($mem, [Convert]::FromBase64String($memB64)); "
	.. "[IO.File]::WriteAllBytes($archive, [Convert]::FromBase64String($archB64)); "
	.. "Get-ChildItem -LiteralPath $topics -Filter *.md -File -ErrorAction SilentlyContinue | ForEach-Object { $f = Check $topics $_.FullName; Remove-Item -LiteralPath $f -Force }; "
	.. "foreach ($f in $topicLines) { $file = Check $bots (Join-Path $topics $f[1]); [IO.File]::WriteAllBytes($file, [Convert]::FromBase64String($f[2])) }"

local WRITE_AGENT = "$ErrorActionPreference = 'Stop'; "
	.. "$c = Join-Path $env:USERPROFILE '.config/opencode'; "
	.. "$a = Join-Path $c 'agents'; "
	.. CHECK
	.. "New-Item -ItemType Directory -Force -Path $a | Out-Null; "
	.. "$file = Check $a (Join-Path $a ($env:BOT_ID + '.md')); "
	.. "$b64 = [Console]::In.ReadToEnd(); "
	.. "[IO.File]::WriteAllBytes($file, [Convert]::FromBase64String($b64))"
-- Only the files this plugin writes: MEMORY.md, archive.md and topics/*.md. The folders go only if they end empty.
local REMOVE = "$ErrorActionPreference = 'Stop'; "
	.. "$c = Join-Path $env:USERPROFILE '.config\\opencode'; "
	.. "$agents = Join-Path $c 'agents'; "
	.. "$bots = Join-Path $c 'bots'; "
	.. CHECK
	.. "$agent = Check $agents (Join-Path $agents ($env:BOT_ID + '.md')); "
	.. "Remove-Item -LiteralPath $agent -Force -ErrorAction SilentlyContinue; "
	.. "$m = Check $bots (Join-Path $bots $env:BOT_ID); "
	.. "$topics = Check $m (Join-Path $m 'topics'); "
	.. "foreach ($d in @($m, $topics)) { if (Test-Path -LiteralPath $d) { if (((Get-Item -LiteralPath $d).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw ('reparse point: ' + $d) } } }; "
	.. "foreach ($f in @((Join-Path $m 'MEMORY.md'), (Join-Path $m 'archive.md'))) { $f = Check $m $f; Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }; "
	.. "if (Test-Path -LiteralPath $topics) { Get-ChildItem -LiteralPath $topics -Filter *.md -File -ErrorAction SilentlyContinue | ForEach-Object { $f = Check $topics $_.FullName; Remove-Item -LiteralPath $f -Force }; "
	.. "if (-not (Get-ChildItem -LiteralPath $topics -Force -ErrorAction SilentlyContinue)) { Remove-Item -LiteralPath $topics -Force -ErrorAction SilentlyContinue } }; "
	.. "if (-not (Get-ChildItem -LiteralPath $m -Force -ErrorAction SilentlyContinue)) { Remove-Item -LiteralPath $m -Force -ErrorAction SilentlyContinue }"

-- PowerShell must not receive scripts via -Command: powershell.exe re-parses its own
-- command line, and embedded double quotes (the newline/tab splits in the writers below)
-- truncate the script there, leaving it waiting on stdin forever. -EncodedCommand
-- (UTF-16LE base64) contains no quotes at all, so no quoting layer can mangle it.
-- Execution policy does not apply to inline commands, so Bypass goes with the switch.
-- The writer scripts are ASCII, so expanding each byte to a UTF-16LE pair is exact here.
function F.powershellArgs(script: string): { string }
	local bytes: { string } = {}
	for i = 1, #script do
		table.insert(bytes, string.char(string.byte(script, i), 0))
	end
	return { "-NoProfile", "-NonInteractive", "-EncodedCommand", Model.base64(table.concat(bytes)) }
end

-- Unknown values are ignored: callers pass the host's platform string, which may be "macos" or "web".
function F.setPlatform(value: string)
	if value == "windows" or value == "linux" then
		platform = value
	end
end

-- PowerShell works on Windows even where Git Bash is installed, so it stays the probe. It is also installed on many
-- Linux hosts, so the script checks $env:OS and exits non-zero there; a successful launch alone no longer means Windows.
function F.platform(process: any): string
	if platform == nil then
		local out = process:RunAsync({
			program = "powershell",
			args = F.powershellArgs("exit [int]($env:OS -ne 'Windows_NT')"),
			timeout = 20,
		})
		platform = if out.ok then "windows" else "linux"
	end
	return platform :: string
end

local function run(process: any, script: string, env: { [string]: string }): (string?, string)
	local spec: { [string]: any }
	if F.platform(process) == "windows" then
		spec = {
			program = "powershell",
			args = F.powershellArgs(script),
			env = env,
			timeout = 20,
		}
	else
		spec = {
			program = "sh",
			args = { "-c", script },
			env = env,
			timeout = 20,
		}
	end
	local out = process:RunAsync(spec)
	if out.ok then
		return nil, out.stdout
	end
	local reason = out.error
	if reason == nil or reason == "" then
		reason = string.sub(out.stderr, 1, 200)
	end
	return reason, ""
end

local function runStdin(process: any, script: string, env: { [string]: string }, input: string): (string?, string)
	local spec: { [string]: any }
	if F.platform(process) == "windows" then
		spec = {
			program = "powershell",
			args = F.powershellArgs(script),
			env = env,
			stdin = input,
			timeout = 30,
		}
	else
		spec = {
			program = "sh",
			args = { "-c", script },
			env = env,
			stdin = input,
			timeout = 30,
		}
	end
	local out = process:RunAsync(spec)
	if out.ok then
		return nil, out.stdout
	end
	local reason = out.error
	if reason == nil or reason == "" then
		reason = string.sub(out.stderr, 1, 200)
	end
	return reason, ""
end

-- The user's config folder. F.home also fills configRoot so the synchronous memoryDir sees the XDG override.
function F.configDir(process: any): string
	if F.platform(process) == "windows" then
		if home == "" then
			return "~/.config/opencode"
		end
		configRoot = F.home(process) .. "\\.config\\opencode"
		return configRoot :: string
	end
	local err, text = run(process, POSIX_CONFIG, {})
	if err ~= nil or text == "" then
		-- Display text only: configRoot stays unset, so no POSIX script receives a literal "~" as CONFIG_DIR.
		return "~/.config/opencode"
	end
	configRoot = text
	return configRoot :: string
end

-- The user's home folder, once.
function F.home(process: any): string
	if home == nil then
		local isWindows = F.platform(process) == "windows"
		local homeScript = if isWindows then HOME_WINDOWS else POSIX_HOME
		local err, text = run(process, homeScript, {})
		home = if err == nil then Model.trim(text) else ""
		if isWindows and home ~= "" then
			configRoot = (home :: string) .. "\\.config\\opencode"
		elseif not isWindows then
			F.configDir(process)
		end
	end
	return home :: string
end

-- Never yields: render code calls it. F.home must have run once (init does it in a task).
function F.memoryDir(_process: any, agentId: string): string
	-- An invalid id never maps to the shared bots folder: that path is granted to the agent in its prompt rules.
	local segment = if validAgentId(agentId) then agentId else "_invalid"
	local base = configRoot or ""
	if base == "" then
		return "~/.config/opencode/bots/" .. segment
	end
	local sep = if string.find(base, "\\", 1, true) then "\\" else "/"
	return base .. sep .. "bots" .. sep .. segment
end

-- Writes MEMORY.md for every bot, and the agent file for bots the plugin owns.
function F.write(process: any, bot: Model.Bot, main: boolean?): string?
	if not validAgentId(bot.agentId) then
		return "invalid agent id"
	end
	F.home(process)
	local isWindows = F.platform(process) == "windows"
	local env: { [string]: string } = { BOT_ID = bot.agentId }
	if not isWindows then
		F.configDir(process)
		if configRoot == nil or configRoot == "" then
			return "no config folder"
		end
		env.CONFIG_DIR = configRoot
	end
	local writer = if isWindows then WRITE else POSIX_WRITE
	local err = runStdin(process, writer, env, Model.writePack(bot))
	if err ~= nil then
		return err
	end
	if bot.owned == true then
		local text = Model.agentMarkdown(bot, F.memoryDir(process, bot.agentId), main)
		if #text > 512000 then
			return "agent prompt is too large"
		end
		local agentWriter = if isWindows then WRITE_AGENT else POSIX_WRITE_AGENT
		local agentErr = runStdin(process, agentWriter, env, Model.base64(text))
		return agentErr
	end
	return nil
end

function F.remove(process: any, agentId: string): string?
	if not validAgentId(agentId) then
		return "invalid agent id"
	end
	local isWindows = F.platform(process) == "windows"
	local env: { [string]: string } = { BOT_ID = agentId }
	if not isWindows then
		F.configDir(process)
		if configRoot == nil or configRoot == "" then
			return "no config folder"
		end
		env.CONFIG_DIR = configRoot
	end
	local remover = if isWindows then REMOVE else POSIX_REMOVE
	return run(process, remover, env)
end

return F
