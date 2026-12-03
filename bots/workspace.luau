--!strict
-- The folder a bot works in. OpenCode treats a directory as a project; the session created inside it shows under
-- that project in the sidebar. The agent file and MEMORY.md stay where agentfile.luau writes them.

local AgentFile = require("./agentfile")
local Model = require("./model")

local W = {}

local ENSURE = "New-Item -ItemType Directory -Force -Path $env:BOT_DIR | Out-Null"
local ENSURE_POSIX = "mkdir -p \"$BOT_DIR\""

-- The path helpers never yield, so they read the platform selected by W.setPlatform or refreshed by the two
-- yielding helpers. Until then they keep the Windows behaviour they always had.
local platform: string? = nil

local function isWin(): boolean
	return platform ~= "linux"
end

local function sep(): string
	return if isWin() then "\\" else "/"
end

local function run(process: any, script: string, env: { [string]: string }): (string?, string)
	local spec: { [string]: any }
	if isWin() then
		spec = {
			program = "powershell",
			args = { "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command", script },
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

-- Unknown values are ignored, as in AgentFile.setPlatform.
function W.setPlatform(value: string)
	if value == "windows" or value == "linux" then
		platform = value
	end
	AgentFile.setPlatform(value)
end

function W.same(a: string, b: string): boolean
	local function norm(path: string): string
		if not isWin() then
			return (string.gsub(path, "/+$", ""))
		end
		path = string.gsub(path, "/", "\\")
		path = (string.gsub(path, "\\+$", ""))
		return string.lower(path)
	end
	return norm(a) == norm(b)
end

function W.isAbsolute(path: string): boolean
	if not isWin() then
		-- Only a "/" root is absolute: "~" is not expanded and a drive letter is just a name on Linux.
		return string.sub(path, 1, 1) == "/"
	end
	if string.match(path, "^%a:[\\/]") ~= nil then
		return true
	end
	return string.sub(path, 1, 2) == "\\\\" or string.sub(path, 1, 2) == "//"
end

function W.join(root: string, child: string): string
	local s = sep()
	local last = string.sub(root, -1)
	if last == s or (isWin() and last == "/") then
		return root .. child
	end
	return root .. s .. child
end

-- A folder name safe to append under the bots root: the agent id, which is a slug.
function W.safeChild(name: string): boolean
	return string.match(name, "^[%w%-]+$") ~= nil
end

function W.defaultRoot(process: any): string
	platform = AgentFile.platform(process)
	local home = AgentFile.home(process)
	if home == "" then
		return ""
	end
	return home .. sep() .. "OpenCode Bots"
end

-- Creates `path` and any missing parent. The path travels in the environment, not inside the script.
function W.ensure(process: any, path: string): string?
	if path == "" or string.find(path, "\n", 1, true) or string.find(path, "\r", 1, true) then
		return "bad path"
	end
	platform = AgentFile.platform(process)
	local script = if isWin() then ENSURE else ENSURE_POSIX
	local err = run(process, script, { BOT_DIR = path })
	return err
end

function W.trim(path: string): string
	local text = Model.trim(path)
	local trailing = if isWin() then "[\\/]+$" else "/+$"
	text = (string.gsub(text, trailing, ""))
	return text
end

return W
