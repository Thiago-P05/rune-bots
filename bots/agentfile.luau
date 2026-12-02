--!strict
-- Writes a bot's files: its agent file (~/.config/opencode/agents/<agent>.md, which OpenCode reloads on change) and
-- its memory (~/.config/opencode/bots/<agent>/MEMORY.md, topics/*.md and archive.md). The BotRecord is the source
-- of truth; the files are regenerated from it. The write goes through the Process service (PowerShell, content as
-- base64 over stdin; only the bot id travels in the environment):
-- Rune's Server requests carry JSON only, so the server's file API cannot take raw bytes. Windows is the MVP target.

local Model = require("./model")

local F = {}

local home: string? = nil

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

local function run(process: any, script: string, env: { [string]: string }): (string?, string)
	local out = process:RunAsync({
		program = "powershell",
		args = { "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command", script },
		env = env,
		timeout = 20,
	})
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
	local out = process:RunAsync({
		program = "powershell",
		args = { "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command", script },
		env = env,
		stdin = input,
		timeout = 30,
	})
	if out.ok then
		return nil, out.stdout
	end
	local reason = out.error
	if reason == nil or reason == "" then
		reason = string.sub(out.stderr, 1, 200)
	end
	return reason, ""
end

-- The user's home folder, once.
function F.home(process: any): string
	if home == nil then
		local err, text = run(process, "[Console]::Out.Write($env:USERPROFILE)", {})
		home = if err == nil then Model.trim(text) else ""
	end
	return home :: string
end

-- Never yields: render code calls it. F.home must have run once (init does it in a task).
function F.memoryDir(_process: any, agentId: string): string
	-- An invalid id never maps to the shared bots folder: that path is granted to the agent in its prompt rules.
	local segment = if validAgentId(agentId) then agentId else "_invalid"
	local base = home or ""
	if base == "" then
		return "~/.config/opencode/bots/" .. segment
	end
	return base .. "\\.config\\opencode\\bots\\" .. segment
end

-- Writes MEMORY.md for every bot, and the agent file for bots the plugin owns.
function F.write(process: any, bot: Model.Bot, main: boolean?): string?
	if not validAgentId(bot.agentId) then
		return "invalid agent id"
	end
	F.home(process)
	local env: { [string]: string } = { BOT_ID = bot.agentId }
	local err = runStdin(process, WRITE, env, Model.writePack(bot))
	if err ~= nil then
		return err
	end
	if bot.owned == true then
		local text = Model.agentMarkdown(bot, F.memoryDir(process, bot.agentId), main)
		if #text > 512000 then
			return "agent prompt is too large"
		end
		local agentErr = runStdin(process, WRITE_AGENT, { BOT_ID = bot.agentId }, Model.base64(text))
		return agentErr
	end
	return nil
end

function F.remove(process: any, agentId: string): string?
	if not validAgentId(agentId) then
		return "invalid agent id"
	end
	local err = run(process, REMOVE, { BOT_ID = agentId })
	return err
end

return F
