--!strict
-- Thin wrappers over the OpenCode HTTP API. Chat, sessions and messages are OpenCode's; this file only reads and
-- sends. No chat store or queue is invented here.

local Model = require("./model")

local C = {}

export type Deps = {
	server: any,
	toast: any,
	t: (key: string, args: { [string]: any }?) -> string,
	-- The host's model catalog, for a session's context window. Optional: a caller that only reads and sends can
	-- leave it out, and contextOf then reports the window as unknown.
	models: any?,
}

function C.request(deps: Deps, method: string, path: string, body: any?, timeout: number?): (any?, string?)
	local response
	if timeout ~= nil then
		-- The fork accepts { timeout } on RequestAsync. Official 1.13 does not; a thrown error falls back.
		local ok, value = pcall(function()
			return deps.server:RequestAsync(method, path, body, { timeout = timeout })
		end)
		if ok and type(value) == "table" then
			response = value
		else
			response = deps.server:RequestAsync(method, path, body)
		end
	else
		response = deps.server:RequestAsync(method, path, body)
	end
	if not response.ok then
		local reason = response.error
		if not reason or reason == "" then
			reason = tostring(response.status) .. " " .. string.sub(response.text or "", 1, 200)
		end
		return nil, reason
	end
	return response.json, nil
end

function C.agents(deps: Deps, version: number): ({ any }, string?)
	local resource = deps.server:Resource("/api/agent", version)
	if resource.status == "error" then
		return {}, resource.error or "error"
	end
	return Model.listOf(resource.json), nil
end

function C.messages(deps: Deps, sessionId: string, version: number): ({ any }, string?)
	local path = "/api/session/" .. deps.server:EncodeUri(sessionId) .. "/message?limit=100&order=desc"
	local resource = deps.server:Resource(path, version)
	if resource.status == "error" then
		return {}, resource.error or "error"
	end
	local list = Model.listOf(resource.json)
	local out = {}
	for i = #list, 1, -1 do
		table.insert(out, list[i])
	end
	return out, nil
end

function C.createSession(deps: Deps, agentId: string, directory: string?): (string?, string?)
	local body: any = { agent = agentId }
	if type(directory) == "string" and directory ~= "" then
		body.location = { directory = directory }
	end
	local json, err = C.request(deps, "POST", "/api/session", body)
	if err then
		return nil, err
	end
	local id = Model.sessionIdOf(json)
	if not id then
		return nil, deps.t("toast.noSession")
	end
	return id, nil
end

export type Location = { projectId: string, projectDirectory: string, canonical: string }

-- Registers `directory` as a project, the same call the app makes when a folder is opened.
function C.location(deps: Deps, directory: string): (Location?, string?)
	local path = "/api/location?location%5Bdirectory%5D=" .. deps.server:EncodeUri(directory)
	local json, err = C.request(deps, "GET", path)
	if err then
		return nil, err
	end
	local data = json
	if type(data) == "table" and type(data.data) == "table" then
		data = data.data
	end
	if type(data) ~= "table" then
		return nil, deps.t("workspace.notRegistered")
	end
	local project = data.project
	if type(project) ~= "table" then
		project = {}
	end
	return {
		projectId = if type(project.id) == "string" then project.id else "",
		projectDirectory = if type(project.directory) == "string" then project.directory else "",
		canonical = if type(project.canonical) == "string" then project.canonical else "",
	}, nil
end

function C.renameProject(deps: Deps, projectId: string, name: string): string?
	if projectId == "" then
		return nil
	end
	local _, err = C.request(deps, "PATCH", "/api/project/" .. deps.server:EncodeUri(projectId), { name = name })
	return err
end

function C.renameSession(deps: Deps, sessionId: string, title: string): string?
	local _, err = C.request(deps, "PATCH", "/api/session/" .. deps.server:EncodeUri(sessionId), { title = title })
	return err
end

function C.moveSession(deps: Deps, sessionId: string, directory: string): string?
	local _, err = C.request(deps, "POST", "/api/session/" .. deps.server:EncodeUri(sessionId) .. "/move", { directory = directory }, 90)
	return err
end

function C.send(deps: Deps, sessionId: string, text: string): string?
	local _, err = C.request(deps, "POST", "/api/session/" .. deps.server:EncodeUri(sessionId) .. "/prompt", { text = text })
	return err
end

-- Asks the server to fold the session's history into a summary (POST /api/session/{id}/compact). The official 1.13
-- build does not serve the endpoint and answers 404: that arrives as an ordinary error, so nothing here depends on it
-- existing. The caller decides what a failure means; init.luau's proactive check ignores it and the panel shows it.
function C.compact(deps: Deps, sessionId: string): string?
	local _, err = C.request(deps, "POST", "/api/session/" .. deps.server:EncodeUri(sessionId) .. "/compact", {})
	return err
end

-- What the next prompt costs and how much the model takes: (used, limit) in tokens. `used` is the last step's input
-- plus both cache halves (what a prompt resends) and `limit` is the model's context window; either is 0 when the host
-- does not know it, and callers render their own "unknown" instead of guessing.
function C.contextOf(deps: Deps, session: any): (number, number)
	if type(session) ~= "table" then
		return 0, 0
	end
	local usage = session.usage
	local used = 0
	if type(usage) == "table" then
		for _, key in { "input", "cacheRead", "cacheWrite" } do
			local value = usage[key]
			if type(value) == "number" and value > 0 then
				used += value
			end
		end
	end
	local limit = 0
	if deps.models ~= nil and type(session.providerId) == "string" and type(session.modelId) == "string" then
		local info = deps.models:Get(session.providerId, session.modelId)
		if type(info) == "table" and type(info.contextLimit) == "number" then
			limit = info.contextLimit
		end
	end
	return math.floor(used), math.floor(limit)
end

function C.stop(deps: Deps, sessionId: string): string?
	local _, err = C.request(deps, "POST", "/api/session/" .. deps.server:EncodeUri(sessionId) .. "/interrupt")
	return err
end

function C.setAgent(deps: Deps, sessionId: string, agentId: string): string?
	local _, err = C.request(deps, "POST", "/api/session/" .. deps.server:EncodeUri(sessionId) .. "/agent", { agent = agentId })
	return err
end

function C.agent(deps: Deps, agentId: string): (any?, string?)
	local json, err = C.request(deps, "GET", "/api/agent/" .. deps.server:EncodeUri(agentId))
	if err then
		return nil, err
	end
	if type(json) == "table" and type(json.data) == "table" then
		return json.data, nil
	end
	return json, nil
end

function C.skills(deps: Deps, version: number): ({ any }, string?)
	local resource = deps.server:Resource("/api/skill", version)
	if resource.status == "error" then
		return {}, resource.error or "error"
	end
	return Model.listOf(resource.json), nil
end

-- The newest messages of a session, oldest first, read once (not cached): for the memory review.
function C.recent(deps: Deps, sessionId: string, limit: number): ({ any }, string?)
	local json, err = C.request(deps, "GET", "/api/session/" .. deps.server:EncodeUri(sessionId) .. "/message?limit=" .. tostring(limit) .. "&order=desc")
	if err then
		return {}, err
	end
	local list = Model.listOf(json)
	local out = {}
	for i = #list, 1, -1 do
		table.insert(out, list[i])
	end
	return out, nil
end

-- OpenCode Automations: the routines tab reads and manages the host's own scheduler, not a plugin one.
function C.automations(deps: Deps, directory: string?, version: number): ({ any }, string?)
	local path = "/api/experimental/automation"
	if type(directory) == "string" and directory ~= "" then
		path = path .. "?directory=" .. deps.server:EncodeUri(directory)
	end
	local resource = deps.server:Resource(path, version)
	if resource.status == "error" then
		return {}, resource.error or "error"
	end
	return Model.listOf(resource.json), nil
end

-- A routine whose `runIn` is "subagent" addresses the bot's agent instead of its chat: the host starts an ephemeral
-- session for the run, so the turn and its tool output never land in the bot's continuous conversation. The chat form
-- is the original one, kept for existing routines.
function C.createAutomation(deps: Deps, name: string, prompt: string, trigger: any, sessionId: string, runIn: string?, agentId: string?, directory: string?): (string?, string?)
	-- A subagent run still needs the bot's session as its parent: the host answers "subagent needs a session to be
	-- its parent" when the body has no sessionID, whatever the action addresses.
	local to = { session = sessionId }
	if runIn == "subagent" and type(agentId) == "string" and agentId ~= "" then
		to = { subagent = agentId }
	end
	local body: any = {
		name = name,
		sessionID = sessionId,
		trigger = trigger,
		action = { type = "prompt", prompt = prompt, to = to },
	}
	if type(directory) == "string" and directory ~= "" then
		body.directory = directory
	end
	local json, err = C.request(deps, "POST", "/api/experimental/automation", body)
	local id = nil
	if type(json) == "table" then
		local data = if type(json.data) == "table" then json.data else json
		id = data.id
	end
	return err, id
end

function C.automationAction(deps: Deps, action: string, id: string): string?
	local _, err = C.request(deps, "POST", "/api/experimental/automation/" .. deps.server:EncodeUri(id) .. "/" .. action)
	return err
end

function C.deleteAutomation(deps: Deps, id: string): string?
	local _, err = C.request(deps, "DELETE", "/api/experimental/automation/" .. deps.server:EncodeUri(id))
	return err
end

return C
