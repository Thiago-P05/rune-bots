--!strict
-- The folder a bot works in. OpenCode treats a directory as a project; the session created inside it shows under
-- that project in the sidebar. The agent file and MEMORY.md stay where agentfile.luau writes them.

local AgentFile = require("./agentfile")
local Model = require("./model")

local W = {}

local ENSURE = "New-Item -ItemType Directory -Force -Path $env:BOT_DIR | Out-Null"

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

function W.same(a: string, b: string): boolean
	local function norm(path: string): string
		path = string.gsub(path, "/", "\\")
		path = (string.gsub(path, "\\+$", ""))
		return string.lower(path)
	end
	return norm(a) == norm(b)
end

function W.isAbsolute(path: string): boolean
	if string.match(path, "^%a:[\\/]") ~= nil then
		return true
	end
	return string.sub(path, 1, 2) == "\\\\" or string.sub(path, 1, 2) == "//"
end

function W.join(root: string, child: string): string
	if string.sub(root, -1) == "\\" or string.sub(root, -1) == "/" then
		return root .. child
	end
	return root .. "\\" .. child
end

-- A folder name safe to append under the bots root: the agent id, which is a slug.
function W.safeChild(name: string): boolean
	return string.match(name, "^[%w%-]+$") ~= nil
end

function W.defaultRoot(process: any): string
	local home = AgentFile.home(process)
	if home == "" then
		return ""
	end
	return home .. "\\OpenCode Bots"
end

-- Creates `path` and any missing parent. The path travels in the environment, not inside the script.
function W.ensure(process: any, path: string): string?
	if path == "" or string.find(path, "\n", 1, true) or string.find(path, "\r", 1, true) then
		return "bad path"
	end
	local err = run(process, ENSURE, { BOT_DIR = path })
	return err
end

function W.trim(path: string): string
	local text = Model.trim(path)
	text = (string.gsub(text, "[\\/]+$", ""))
	return text
end

return W
