--!strict
-- Bots: persistent bots built on OpenCode agents, after Rakazo and OpenBot. A bot is an agent with a face, one
-- continuous session (opened in the main view), a memory, skills and routines (OpenCode automations). The plugin adds
-- an icon-only left-sidebar section, a settings-style panel per bot, a new-bot dialog and a settings page.

local plugin = require("@opencode/plugin")
local Model = require("@self/model")
local Chat = require("@self/chat")
local View = require("@self/view")
local Avatar = require("@self/avatar")
local AgentFile = require("@self/agentfile")
local Workspace = require("@self/workspace")
local Team = require("@self/team")

local PANEL = "bots"

return plugin.defineWindow(function(ctx)
	local i18n = ctx:GetService("I18n")
	local server = ctx:GetService("Server")
	local layout = ctx:GetService("Layout")
	local store = ctx:GetService("Store")
	local toast = ctx:GetService("Toast")
	local sessions = ctx:GetService("Sessions")
	local process = ctx:GetService("Process")
	local models = ctx:GetService("Models")
	local system = ctx:GetService("System")

	-- Pin the file and path backends from the host's OS before any bot write. "App" is absent on older hosts, so guard
	-- the read: each backend then keeps its own PowerShell-first probe as the fallback. setPlatform ignores values it
	-- does not know ("macos", "web"), so those also fall back to the probe.
	local ok, value = pcall(function()
		local app = ctx:GetService("App")
		return if app ~= nil then (app :: any).Platform else nil
	end)
	if not ok then
		-- No App service: the existing probe decides the backend. setPlatform below ignores nil.
		value = nil
	end
	if type(value) == "string" then
		AgentFile.setPlatform(value :: string)
		Workspace.setPlatform(value :: string)
	end

	Avatar.setImages(ctx:GetService("Images"))

	local function t(key: string, args: { [string]: any }?): string
		return i18n:T(key, args)
	end

	local deps = { server = server, toast = toast, t = t, models = models }
	local bots = store:Value("bots", {})
	local prefs = store:Value("prefs", { selected = nil, sidebarSize = "medium", followPointer = true, defaultMaterial = "solid", recent = {} })
	local changed = ctx:CreateSignal()
	local agentsVersion = 0
	local anim = ctx:CreateSignal()
	local disposed = false
	ctx.Disposing:Connect(function()
		disposed = true
	end)

	local tickLive: () -> ()

	local function getBots(): { [string]: Model.Bot }
		local value = bots:Get()
		return if type(value) == "table" then value else {}
	end

	local function setBots(nextBots: { [string]: Model.Bot })
		bots:Set(nextBots)
		changed:Fire()
	end

	-- A record written by an older build or hand-edited may miss fields; fill them once on load so render never indexes
	-- nil. The store is written back only when something actually changed.
	local function normalizeBots()
		local all = getBots()
		local nextBots: { [string]: Model.Bot } = {}
		local dirty = false
		for id, value in all do
			if type(value) ~= "table" then
				dirty = true
				continue
			end
			local bot = table.clone(value) :: any
			if type(bot.name) ~= "string" then
				bot.name = id
				dirty = true
			end
			if type(bot.avatarId) ~= "string" or not table.find(Model.AVATARS, bot.avatarId) then
				bot.avatarId = "cat"
				dirty = true
			end
			if type(bot.color) ~= "string" then
				bot.color = Avatar.defaultColor(bot.avatarId)
				dirty = true
			end
			if type(bot.createdAt) ~= "number" then
				bot.createdAt = Model.now()
				dirty = true
			end
			if type(bot.memories) ~= "table" then
				bot.memories = {}
				dirty = true
			end
			-- Bots created before bases existed keep base nil; they inherit Build like new bots.
			if bot.owned == true and bot.base ~= "build" and bot.base ~= "plan" then
				bot.base = "build"
				dirty = true
			end
			nextBots[id] = bot :: Model.Bot
		end
		if dirty then
			setBots(nextBots)
		end
	end
	normalizeBots()

	local function getPrefs(): { [string]: any }
		local value = prefs:Get()
		return if type(value) == "table" then value else {}
	end

	local function setPref(key: string, value: any)
		local nextPrefs = table.clone(getPrefs())
		nextPrefs[key] = value
		prefs:Set(nextPrefs)
		changed:Fire()
	end

	local function selectedBot(): Model.Bot?
		local all = getBots()
		local id = getPrefs().selected
		if type(id) == "string" and all[id] ~= nil then
			return all[id]
		end
		for _, bot in all do
			return bot
		end
		return nil
	end

	local function updateBot(id: string, patch: { [string]: any })
		local all = getBots()
		local current = all[id]
		if current == nil then
			return
		end
		local nextBot = table.clone(current) :: any
		for key, value in patch do
			nextBot[key] = value
		end
		local nextBots = table.clone(all)
		nextBots[id] = nextBot :: Model.Bot
		setBots(nextBots)
	end

	-- Layout:OpenSession is fork-only: the official Rune 1.15 reports the same contract but has
	-- no such method. Probe the call so the plugin stays natural to both hosts.
	local function openSession(id: string): boolean
		return pcall(function()
			(layout :: any):OpenSession(id)
		end)
	end

	-- The official host exposes Tabs:Open, which opens/focuses a session tab and closes Settings;
	-- Layout:OpenSession is fork-only. Prefer Tabs so clicking a bot always lands in its chat.
	local function openTab(id: string): boolean
		local ok, tabs = pcall(function()
			return ctx:GetService("Tabs")
		end)
		if not ok or tabs == nil or type((tabs :: any).Open) ~= "function" then
			return false
		end
		local opened, tabId = pcall(function()
			return (tabs :: any):Open({ sessionId = id, focus = true })
		end)
		return opened and tabId ~= nil
	end

	-- A press on a bot that has no chat yet is "talk to it", not "open its settings": the chat is made first and
	-- opened, exactly as the panel's Start chat button does. A second press while the first is still creating joins
	-- the one in flight instead of making a second chat.
	local startChat: (bot: Model.Bot) -> ()
	local starting: { [string]: boolean } = {}

	-- Opening a chat is also what tells the sidebar which bots matter: the grid is capped, so the ones in view are the
	-- main bot and the last ones used. One prefs write carries both, as before (recent list first, the newest on top,
	-- never longer than a few screens' worth).
	local function rememberBot(id: string)
		local current = getPrefs()
		local previous = current.recent or {}
		local recent: { string } = { id }
		for _, entry in previous do
			if entry ~= id and #recent < 40 then
				table.insert(recent, entry)
			end
		end
		local nextPrefs = table.clone(current)
		nextPrefs.selected = id
		nextPrefs.recent = recent
		prefs:Set(nextPrefs)
		changed:Fire()
	end

	local function openChat(bot: Model.Bot)
		rememberBot(bot.id)
		local sessionId = bot.sessionId
		if sessionId == nil then
			if starting[bot.id] then
				return
			end
			starting[bot.id] = true
			startChat(bot)
			starting[bot.id] = nil
			return
		end
		if openTab(sessionId) then
			-- The bot's settings tab is listed beside its chat without taking the view (Rakazo's right-hand panel).
			pcall(function()
				layout:OpenPanel(PANEL, { sessionId = sessionId, background = true })
			end)
		elseif openSession(sessionId) then
			pcall(function()
				layout:OpenPanel(PANEL, { sessionId = sessionId, background = true })
			end)
		else
			local openedPanel = pcall(function()
				layout:OpenPanel(PANEL, { sessionId = sessionId })
			end)
			if not openedPanel then
				layout:OpenPanel(PANEL)
			end
		end
	end

	local createBot: (spec: any) -> Model.Bot?

	local function writeFiles(bot: Model.Bot): string?
		local memories = bot.memories
		if memories ~= nil then
			local compacted = Model.compact(memories)
			if compacted ~= memories then
				local copy = table.clone(bot)
				copy.memories = compacted
				updateBot(bot.id, { memories = compacted })
				bot = copy
			end
		end
		return AgentFile.write(process, bot, getPrefs().mainBot == bot.id)
	end

	-- Serializes writes per bot: never two at once for the same id. A request that arrives while one runs marks the id
	-- dirty; when it finishes, the latest record (re-read from the store) is written again. `fallback` covers a bot
	-- created but not stored yet.
	local writing: { [string]: boolean } = {}
	local pendingWriteBots: { [string]: boolean } = {}
	local function writeBot(id: string, fallback: Model.Bot?): string?
		if writing[id] then
			pendingWriteBots[id] = true
			return nil
		end
		writing[id] = true
		local err: string? = nil
		local explicit = fallback
		repeat
			pendingWriteBots[id] = false
			local bot = getBots()[id]
			if bot == nil and explicit ~= nil then
				bot = explicit
				explicit = nil
			end
			if bot == nil then
				break
			end
			err = writeFiles(bot)
		until not pendingWriteBots[id]
		writing[id] = nil
		return err
	end

	local function refreshAgents()
		agentsVersion += 1
		changed:Fire()
	end

	-- The parent folder from Settings, or %USERPROFILE%\OpenCode Bots the first time a bot needs one.
	local function botsRoot(): (string?, string?)
		-- App is optional: resolve the shared platform before trim/isAbsolute below, which cannot yield.
		Workspace.setPlatform(AgentFile.platform(process))
		local saved = getPrefs().botsRoot
		local root = if type(saved) == "string" then Workspace.trim(saved) else ""
		if root == "" then
			root = Workspace.defaultRoot(process)
			if root == "" then
				return nil, t("workspace.noHome")
			end
			local err = Workspace.ensure(process, root)
			if err ~= nil then
				return nil, err
			end
			setPref("botsRoot", root)
		end
		if not Workspace.isAbsolute(root) then
			return nil, t("workspace.badRoot")
		end
		return root, nil
	end

	-- Makes <root>\<agentId>, registers it, and refuses it when OpenCode still calls a parent the project.
	-- `existing` keeps a bot in the folder it already has when the parent setting changes.
	local function prepareFolder(agentId: string, name: string, existing: string?): (string?, string?)
		-- Same reason as botsRoot: trim/join/same run before the first async refresh when a root is already saved.
		Workspace.setPlatform(AgentFile.platform(process))
		if not Workspace.safeChild(agentId) then
			return nil, t("workspace.badRoot")
		end
		local directory = if type(existing) == "string" then Workspace.trim(existing) else ""
		if directory == "" then
			local root, rootErr = botsRoot()
			if rootErr ~= nil or root == nil then
				return nil, rootErr
			end
			directory = Workspace.join(root, agentId)
		end
		local made = Workspace.ensure(process, directory)
		if made ~= nil then
			return nil, made
		end
		local loc, locErr = Chat.location(deps, directory)
		if locErr ~= nil or loc == nil then
			return nil, locErr or t("workspace.notRegistered")
		end
		local own = Workspace.same(loc.projectDirectory, directory) or Workspace.same(loc.canonical, directory)
		if not own then
			local parent = if loc.projectDirectory ~= "" then loc.projectDirectory else loc.canonical
			if parent == "" then
				return nil, t("workspace.notRegistered")
			end
			return nil, t("workspace.notOwn", { parent = parent })
		end
		if loc.projectId ~= "" then
			Chat.renameProject(deps, loc.projectId, name)
		end
		return directory, nil
	end

	function startChat(bot: Model.Bot)
		local directory, folderErr = prepareFolder(bot.agentId, bot.name, bot.directory)
		if folderErr ~= nil or directory == nil then
			toast:Show({ title = t("toast.error"), description = folderErr or t("workspace.notRegistered"), variant = "error" })
			return
		end
		local sessionId, err = Chat.createSession(deps, bot.agentId, directory)
		if err ~= nil or sessionId == nil then
			toast:Show({ title = t("toast.error"), description = err or t("toast.noSession"), variant = "error" })
			return
		end
		Chat.renameSession(deps, sessionId, bot.name)
		local all = getBots()
		local nextBots = table.clone(all)
		local updated = table.clone(bot) :: Model.Bot
		updated.sessionId = sessionId
		updated.directory = directory
		nextBots[bot.id] = updated
		setBots(nextBots)
		openChat(updated)
	end

	type Live = { state: string, since: number, prev: string?, prevAge: number, changed: number, busySince: number, wasBusy: boolean }
	local live: { [string]: Live } = {}
	local hovered: string? = nil

	local function liveOf(bot: Model.Bot): Live
		local entry = live[bot.id]
		if entry == nil then
			local now = os.clock()
			entry = { state = "idle", since = now, prev = nil, prevAge = 0, changed = now - 10, busySince = 0, wasBusy = false }
			live[bot.id] = entry
		end
		return entry :: Live
	end

	local function setState(entry: Live, state: string, now: number)
		if entry.state ~= state then
			entry.prev = entry.state
			entry.prevAge = now - entry.since
			entry.state = state
			entry.since = now
			entry.changed = now
		end
	end

	-- The bot's state from its session: waiting while it needs the user, thinking then working while a turn runs,
	-- done for a while after it, blocked when the turn failed, idle otherwise. "waiting" needs the detailed status
	-- (1.15+); on 1.13 the busy and lastErrorStatus pair drives the rest as before.
	function tickLive(): any
		local now = os.clock()
		local changed = false
		local busyAny = false
		for _, bot in getBots() do
			local entry = liveOf(bot)
			local before = entry.state
			local session = if bot.sessionId then sessions:Get(bot.sessionId) else nil
			local status = if session ~= nil and type(session.status) == "string" then session.status else nil
			local waiting = status == "waiting-permission" or status == "waiting-question"
			local busy = session ~= nil and (session.busy == true or status == "busy")
			if waiting then
				if not entry.wasBusy then
					entry.busySince = now
				end
				setState(entry, "waiting", now)
			elseif busy then
				-- A turn resuming after a permission or a question starts its thinking beat again.
				if not entry.wasBusy or entry.state == "waiting" then
					entry.busySince = now
				end
				setState(entry, if now - entry.busySince < 2.2 then "thinking" else "working", now)
			elseif entry.wasBusy then
				local failed = status == "error" or (session ~= nil and session.lastErrorStatus ~= nil)
				setState(entry, if failed then "blocked" else "done", now)
			elseif status == "error" then
				setState(entry, "blocked", now)
			elseif entry.state == "waiting" then
				setState(entry, "idle", now)
			elseif entry.state == "done" and now - entry.since > 8 then
				setState(entry, "idle", now)
			end
			if entry.wasBusy ~= (busy or waiting) then
				changed = true
			end
			entry.wasBusy = busy or waiting
			if entry.state ~= before then
				changed = true
			end
			if entry.wasBusy then
				busyAny = true
			end
		end
		if Avatar.pending() then
			-- A requested frame is still decoding (or was just re-requested after the host evicted
			-- its id): keep repainting until it settles, even with an idle fleet.
			busyAny = true
		end
		return { changed = changed, busy = busyAny }
	end

	local function statusOf(bot: Model.Bot): string
		return liveOf(bot).state
	end

	-- Five clicks inside 1.2 s celebrate with the avatar's own `done` pose (spin, lift, ribbons).
	local bursts: { [string]: { count: number, last: number, untilAt: number } } = {}
	local function bumpBot(id: string)
		local now = os.clock()
		local burst = bursts[id]
		if burst == nil or now - burst.last > 2.0 then
			burst = { count = 0, last = now, untilAt = 0 }
		end
		burst.count += 1
		burst.last = now
		if burst.count >= 4 and burst.untilAt <= now then
			burst.count = 0
			burst.untilAt = now + 2.5
		end
		bursts[id] = burst
		anim:Fire()
	end

	-- A press opens the chat; a second press on the same bot within DOUBLE_PRESS seconds also brings the bot's panel
	-- (its settings tab beside the chat) to the front. Rune reports presses only, so the double click is timed here.
	local DOUBLE_PRESS = 0.4
	local lastPress: { [string]: number } = {}
	local function pressBot(bot: Model.Bot)
		local now = os.clock()
		local previous = lastPress[bot.id]
		local double = previous ~= nil and now - previous <= DOUBLE_PRESS
		if double then
			lastPress[bot.id] = nil
		else
			lastPress[bot.id] = now
		end
		bumpBot(bot.id)
		openChat(bot)
		if double then
			local fresh = getBots()[bot.id] or bot
			local sessionId = fresh.sessionId
			if sessionId ~= nil then
				pcall(function()
					layout:OpenPanel(PANEL, { sessionId = sessionId })
				end)
			end
		end
	end

	local function animation(bot: Model.Bot): (string, number, any?)
		local now = os.clock()
		local burst = bursts[bot.id]
		if burst ~= nil and burst.untilAt > now then
			return "done", now - (burst.untilAt - 2.5), nil
		end
		local entry = liveOf(bot)
		local blend = nil
		if entry.prev ~= nil and now - entry.changed < 0.4 then
			blend = { state = entry.prev, mood = "neutral", age = entry.prevAge, t = (now - entry.changed) / 0.4 }
		end
		return entry.state, now - entry.since, blend
	end

	-- Where the pointer is over the bots row: which bot and which of its 3x3 cells. Rune reports only enter and leave,
	-- so each tile is split into cells and the eyes follow the cell the pointer is in; the other bots look toward it.
	local pointer: { id: string, x: number, y: number }? = nil
	local function setHover(id: string?, x: number?, y: number?)
		if id == nil then
			if pointer ~= nil then
				pointer = nil
				hovered = nil
				anim:Fire()
			end
			return
		end
		pointer = { id = id, x = x or 0, y = y or 0 }
		hovered = id
		anim:Fire()
	end

	-- The pointer over the bots section but not on a tile (the space around and between the bots, the heading). The
	-- section-wide grid calls this; kept apart from `pointer` so a tile's leave and a band cell's enter, which can
	-- arrive in either order, never cancel each other. The key identifies the cell, so a stale leave cannot clear a
	-- newer enter.
	local band: { key: string, x: number, y: number }? = nil
	local function setBand(x: number?, y: number?, key: string?)
		if x == nil then
			if key == nil or (band ~= nil and band.key == key) then
				band = nil
				anim:Fire()
			end
			return
		end
		band = { key = key or "", x = x, y = y or 0 }
		anim:Fire()
	end

	-- Only the tile that owns the pointer may clear it: moving between two cells fires leave and enter, and the leave
	-- of the old cell must not undo the enter of the new one.
	local function clearHover(id: string)
		if pointer ~= nil and pointer.id == id then
			pointer = nil
			hovered = nil
			anim:Fire()
		end
	end

	local function gazeFor(bot: Model.Bot, order: { string }): any?
		if getPrefs().followPointer == false then
			return nil
		end
		local at = pointer
		if at == nil then
			local over = band
			if over == nil then
				return nil
			end
			-- The tiles are one horizontal line: a bot looks toward the band cell from its own place on that line,
			-- so the eyes reach the pointer in the empty space instead of only on the bot itself.
			local index = 0
			for position, id in order do
				if id == bot.id then
					index = position
				end
			end
			if index == 0 or #order == 0 then
				return nil
			end
			local centre = ((index - 0.5) / #order) * 2 - 1
			local dx = (over.x - centre * 0.8) * 0.9
			return {
				x = math.max(-1, math.min(1, dx)),
				y = over.y * 0.7,
				weight = 0.7,
			}
		end
		if at.id == bot.id then
			return { x = at.x, y = at.y, weight = 1 }
		end
		local mine, theirs = 0, 0
		for index, id in order do
			if id == bot.id then
				mine = index
			elseif id == at.id then
				theirs = index
			end
		end
		if mine == 0 or theirs == 0 then
			return nil
		end
		return { x = if theirs > mine then 0.9 else -0.9, y = at.y * 0.5, weight = 0.8 }
	end

	-- Waits until the server lists an agent whose file was just written (OpenCode watches its agents folder).
	local function waitAgent(id: string): boolean
		for _ = 1, 20 do
			server:Invalidate("/api/agent")
			local json = Chat.request(deps, "GET", "/api/agent")
			for _, agent in Model.listOf(json) do
				if type(agent) == "table" and agent.id == id then
					return true
				end
			end
			task.wait(0.5)
		end
		return false
	end

	local function fail(message: string)
		toast:Show({ title = t("toast.error"), description = message, variant = "error" })
	end

	-- Creates an owned bot: writes its files, waits for OpenCode to load the agent, then opens its session (or moves
	-- spec.sessionId, an existing chat, onto the new agent).
	function createBot(spec: any): Model.Bot?
		local all = getBots()
		-- An agent that already answers on /api/agent (made by hand, or a bot file from another install) is taken too:
		-- its file must not be overwritten.
		local taken: { [string]: any } = {}
		for key in all do
			taken[key] = true
		end
		server:Invalidate("/api/agent")
		local json = Chat.request(deps, "GET", "/api/agent")
		for _, agent in Model.listOf(json) do
			if type(agent) == "table" and type(agent.id) == "string" then
				taken[agent.id] = true
			end
		end
		local id = Model.slug(spec.name, taken)
		local bot: Model.Bot = {
			id = id,
			agentId = id,
			base = spec.base or "build",
			sessionId = nil,
			name = spec.name,
			avatarId = spec.avatarId,
			color = spec.color,
			material = spec.material,
			owned = true,
			description = if spec.description and spec.description ~= "" then spec.description else spec.name,
			instructions = spec.instructions,
			model = spec.model,
			permission = spec.permission or (if (spec.base or "build") == "plan" then "readonly" else "ask"),
			skillsMode = "all",
			skills = {},
			memories = spec.memories or {},
			history = {},
			routineMeta = spec.routineMeta or {},
			createdAt = spec.createdAt or Model.now(),
		}
		local writeErr = writeBot(id, bot)
		if writeErr ~= nil then
			fail(writeErr)
			return nil
		end
		if not waitAgent(id) then
			fail(t("toast.agentNotLoaded"))
			return nil
		end
		if type(spec.sessionId) == "string" then
			local moveErr = Chat.setAgent(deps, spec.sessionId, id)
			if moveErr ~= nil then
				fail(moveErr)
				return nil
			end
			bot.sessionId = spec.sessionId
		else
			local directory, folderErr = prepareFolder(id, spec.name, nil)
			if folderErr ~= nil or directory == nil then
				fail(folderErr or t("workspace.notRegistered"))
				local saved = table.clone(getBots())
				saved[id] = bot
				setBots(saved)
				refreshAgents()
				if not spec.quiet then
					setPref("selected", id)
				end
				return bot
			end
			bot.directory = directory
			local sessionId, err = Chat.createSession(deps, id, directory)
			if err ~= nil or sessionId == nil then
				fail(err or t("toast.noSession"))
				return nil
			end
			Chat.renameSession(deps, sessionId, spec.name)
			bot.sessionId = sessionId
		end
		local nextBots = table.clone(getBots())
		nextBots[id] = bot
		setBots(nextBots)
		refreshAgents()
		if not spec.quiet then
			setPref("selected", id)
		end
		return bot
	end

	-- A bot adopted before adoption made copies: turn it into an owned one, keeping its chat, memory and routines.
	local function makeEditable(bot: Model.Bot): Model.Bot?
		local agent = Chat.agent(deps, bot.agentId) or {}
		local made = createBot({
			name = bot.name,
			description = Model.agentDescription(agent),
			instructions = Model.agentInstructions(agent),
			model = Model.agentModel(agent),
			avatarId = bot.avatarId,
			color = bot.color,
			material = bot.material,
			memories = bot.memories,
			routineMeta = bot.routineMeta,
			sessionId = bot.sessionId,
			createdAt = bot.createdAt,
		})
		if made ~= nil then
			local nextBots = table.clone(getBots())
			nextBots[bot.id] = nil
			setBots(nextBots)
			setPref("selected", made.id)
		end
		return made
	end

	-- Saves a bot and rewrites its files shortly after, once for a burst of edits.
	local pendingWrite: { [string]: boolean } = {}
	local pendingRename: { [string]: boolean } = {}
	local function saveBot(id: string, patch: { [string]: any }, quiet: boolean?)
		local before = getBots()[id]
		if before == nil then
			return
		end
		if patch.instructions ~= nil and patch.instructions ~= before.instructions and (before.instructions or "") ~= "" then
			local history = table.clone(before.history or {})
			table.insert(history, 1, { text = before.instructions or "", at = Model.now() })
			while #history > 10 do
				table.remove(history)
			end
			patch.history = history
		end
		updateBot(id, patch)
		if patch.name ~= nil and patch.name ~= before.name then
			pendingRename[id] = true
		end
		if pendingWrite[id] then
			return
		end
		pendingWrite[id] = true
		task.spawn(function()
			task.wait(0.6)
			pendingWrite[id] = nil
			local bot = getBots()[id]
			if bot == nil then
				return
			end
			if pendingRename[id] then
				pendingRename[id] = nil
				local directory = bot.directory
				local loc = if type(directory) == "string" and directory ~= "" then Chat.location(deps, directory) else nil
				if loc ~= nil and type(directory) == "string" and (Workspace.same(loc.projectDirectory, directory) or Workspace.same(loc.canonical, directory)) then
					Chat.renameProject(deps, loc.projectId, bot.name)
				end
				if bot.sessionId ~= nil then
					Chat.renameSession(deps, bot.sessionId, bot.name)
				end
			end
			local err = writeBot(id)
			server:Invalidate("/api/agent")
			refreshAgents()
			if err ~= nil then
				fail(err)
			elseif not quiet then
				toast:Show({ title = t("toast.saved"), variant = "success" })
			end
		end)
	end

	-- Memory (Rakazo's MEMORY.md, OpenBot's agent memories). A topic key rewrites that fact and archives the old
	-- line. Origin "manual" is the user's; automatic review and other bots do not replace or delete it.
	-- Returns saved, reason ("secret" | "empty" | "protected").
	local function addMemory(id: string, text: string, origin: string, by: string?, topic: string?): (boolean, string?)
		local bot = getBots()[id]
		if bot == nil then
			return false, "empty"
		end
		local memories, archive, reason = Model.remember(bot.memories or {}, bot.archive or {}, text, origin, topic, by)
		if memories == nil then
			return false, reason
		end
		saveBot(id, { memories = memories, archive = archive }, origin ~= "manual")
		return true, nil
	end

	local function editMemory(id: string, memoryId: string, patch: { [string]: any }?, actor: string?): (boolean, string?)
		local bot = getBots()[id]
		if bot == nil then
			return false, "empty"
		end
		local memories: { Model.Memory } = {}
		local found = false
		for _, memory in bot.memories or {} do
			if memory.id == memoryId then
				found = true
				if actor == "bot" and memory.origin == "manual" then
					return false, "protected"
				end
				if patch ~= nil then
					local copy = table.clone(memory) :: any
					for key, value in patch do
						copy[key] = value
					end
					if patch.essential ~= nil and actor ~= "bot" then
						copy.pinned = patch.essential == true
					end
					table.insert(memories, copy :: Model.Memory)
				end
			else
				table.insert(memories, memory)
			end
		end
		if not found then
			return false, nil
		end
		saveBot(id, { memories = memories }, true)
		return true, nil
	end

	-- A turn is the user talking only when they wrote it: messages another bot sends, replies between bots and routine
	-- runs are not the user and must never teach memories.
	local function isUserTurn(message: any): boolean
		local text = Model.textOf(message)
		return string.sub(text, 1, 18) ~= "[Message from bot "
			and string.sub(text, 1, 16) ~= "[Reply from bot "
			and string.sub(text, 1, 8) ~= "[Routine"
	end

	-- Learns the facts a bot writes at the end of a reply: the hidden <!-- remember topic: fact --> comment new replies
	-- use, or the old <remember topic="…"> tag. Only a reply to the user's own message teaches; a reply to another bot
	-- or to a routine does not. A session this window holds is read when its messages change; any other bot's session
	-- (one a teammate or a routine talks to) every 15 s. The cursor only passes completed messages, so a reply still
	-- streaming is read again once it is done.
	local reviewed: { [string]: number } = {}
	local reviewTick = 0
	local function reviewMemories()
		reviewTick += 1
		for _, bot in getBots() do
			if bot.sessionId ~= nil then
				local session = sessions:Get(bot.sessionId)
				local due = false
				if session ~= nil then
					due = not session.busy and reviewed[bot.id] ~= session.messagesVersion
					if due then
						reviewed[bot.id] = session.messagesVersion
					end
				else
					due = reviewTick % 5 == 0
				end
				if due then
					-- 100, not 20: a long turn (many tool steps) can push the user message that started it out of a
					-- smaller window, and then its final reply would not teach.
					local messages = Chat.recent(deps, bot.sessionId :: string, 100)
					local cursor = bot.memoryCursor or ""
					local newest = cursor
					local userTurn = false
					for _, message in messages do
						local messageId = if type(message) == "table" then tostring(message.id or "") else ""
						local role = Model.roleOf(message)
						if role == "assistant" and not (type(message.time) == "table" and message.time.completed ~= nil) then
							break
						end
						if role == "user" then
							userTurn = isUserTurn(message)
						elseif messageId > cursor and role == "assistant" and userTurn then
							for _, fact in Model.rememberTags(Model.textOf(message)) do
								addMemory(bot.id, fact.text, "automatic", nil, fact.topic)
							end
						end
						if messageId > newest then
							newest = messageId
						end
					end
					if newest ~= cursor then
						updateBot(bot.id, { memoryCursor = newest })
					end
				end
			end
		end
	end

	-- The main bot (Rakazo's fleetManagement) may read and change the others; there is one at most. Both agent files
	-- change: the main bot's prompt tells it so.
	local function setMain(id: string?)
		local before = getPrefs().mainBot
		setPref("mainBot", id)
		for _, botId in { before, id } do
			local bot = if type(botId) == "string" then getBots()[botId] else nil
			if bot ~= nil then
				task.spawn(function()
					writeBot(bot.id)
					server:Invalidate("/api/agent")
				end)
			end
		end
	end

	-- What a new session must be told so a fresh chat does not start blind: the open work and the facts learned lately.
	-- It lives in the record, not only in topics/handoff.md, so the agent file carries it; memory itself is only read.
	-- Returns false when there is nothing to hand off.
	local function writeHandoff(bot: Model.Bot): boolean
		local work: { Model.WorkItem } = bot.openWork or {}
		local open: { Model.WorkItem } = {}
		for _, item in work do
			if item.done ~= true and Model.trim(item.text) ~= "" then
				table.insert(open, item)
			end
		end
		local memories: { Model.Memory } = bot.memories or {}
		local recent: { Model.Memory } = {}
		for index = math.max(1, #memories - 9), #memories do
			table.insert(recent, memories[index])
		end
		if #open == 0 and #recent == 0 then
			return false
		end
		local lines: { string } = { "# Handoff", Model.day(Model.now()), "" }
		if #open > 0 then
			table.insert(lines, "## Open work")
			for _, item in open do
				table.insert(lines, Model.workLine(item))
			end
			table.insert(lines, "")
		end
		if #recent > 0 then
			table.insert(lines, "## Recent facts")
			for _, memory in recent do
				table.insert(lines, Model.factLine(memory))
			end
			table.insert(lines, "")
		end
		if #open > 0 then
			table.insert(lines, "## Next")
			for _, item in open do
				table.insert(lines, "- " .. Model.oneLine(item.text))
			end
		end
		local text = table.concat(lines, "\n")
		-- Model.HANDOFF_LIMIT, the same budget the memory gets: a brief, not a document. A long one is trimmed at a
		-- line break so the markdown does not end mid-fact.
		if #text > Model.HANDOFF_LIMIT then
			local cut = string.sub(text, 1, Model.HANDOFF_LIMIT)
			local head = string.match(cut, ".*\n")
			if head ~= nil then
				text = head
			else
				text = cut
			end
		end
		updateBot(bot.id, { handoff = text, handoffAt = Model.now() })
		-- Written before the session exists: the agent file the new session loads already carries the brief.
		writeBot(bot.id)
		return true
	end

	local function newConversation(bot: Model.Bot)
		local directory, folderErr = prepareFolder(bot.agentId, bot.name, bot.directory)
		if folderErr ~= nil or directory == nil then
			fail(folderErr or t("workspace.notRegistered"))
			return
		end
		writeHandoff(bot)
		local sessionId, err = Chat.createSession(deps, bot.agentId, directory)
		if err ~= nil or sessionId == nil then
			fail(err or t("toast.noSession"))
			return
		end
		Chat.renameSession(deps, sessionId, bot.name)
		updateBot(bot.id, { sessionId = sessionId, directory = directory })
		local fresh = getBots()[bot.id]
		if fresh ~= nil then
			openChat(fresh)
		end
	end

	-- Existing chats stay where they were until this runs. A bot that already has a folder keeps it.
	local function moveChat(bot: Model.Bot)
		if bot.sessionId == nil then
			startChat(bot)
			return
		end
		local directory, folderErr = prepareFolder(bot.agentId, bot.name, bot.directory)
		if folderErr ~= nil or directory == nil then
			fail(folderErr or t("workspace.notRegistered"))
			return
		end
		local err = Chat.moveSession(deps, bot.sessionId, directory)
		if err ~= nil then
			fail(err)
			return
		end
		Chat.renameSession(deps, bot.sessionId, bot.name)
		updateBot(bot.id, { directory = directory })
		toast:Show({ title = t("workspace.moved"), variant = "success" })
	end

	local function setBotsRoot(path: string): boolean
		local root = Workspace.trim(path)
		if root == "" then
			setPref("botsRoot", nil)
			toast:Show({ title = t("toast.saved"), variant = "success" })
			return true
		end
		if not Workspace.isAbsolute(root) then
			fail(t("workspace.badRoot"))
			return false
		end
		local err = Workspace.ensure(process, root)
		if err ~= nil then
			fail(err)
			return false
		end
		setPref("botsRoot", root)
		toast:Show({ title = t("toast.saved"), variant = "success" })
		return true
	end

	local function pickDirectory(): string?
		local ok, workspace = pcall(function()
			return ctx:GetService("Workspace")
		end)
		if not ok or workspace == nil then
			fail(t("workspace.noPicker"))
			return nil
		end
		local method = (workspace :: any).PickDirectoryAsync
		if type(method) ~= "function" then
			fail(t("workspace.noPicker"))
			return nil
		end
		local pickedOk, path = pcall(function()
			return workspace:PickDirectoryAsync({ title = t("workspace.pick") })
		end)
		if pickedOk and type(path) == "string" and Workspace.trim(path) ~= "" then
			return Workspace.trim(path)
		end
		return nil
	end

	local function runRoutine(bot: Model.Bot, name: string, prompt: string)
		if bot.sessionId == nil then
			return
		end
		-- A routine run is not the user talking: the prefix keeps that turn from teaching memories.
		local body = if string.sub(prompt, 1, 8) == "[Routine" then prompt else "[Routine: " .. name .. "] " .. prompt
		local err = Chat.send(deps, bot.sessionId, body)
		if err ~= nil then
			fail(err)
		else
			toast:Show({ title = t("routines.ran", { name = name }), variant = "success" })
		end
	end

	local function applyBehavior(bot: Model.Bot)
		saveBot(bot.id, {})
	end

	local function removeBot(bot: Model.Bot)
		-- Routines outlive the record: delete the bot's automations first so they stop firing. Errors are shown but do
		-- not keep the bot from being removed.
		local directory = bot.directory
		local sessionId = bot.sessionId
		if (type(directory) ~= "string" or directory == "") and sessionId ~= nil then
			local session = sessions:Get(sessionId)
			directory = if session ~= nil and type(session.directory) == "string" then session.directory else nil
		end
		local ok, cleanupErr = pcall(function()
			-- Resource answers from its cache and fetches in the background: in a handler, wait for the read to land so
			-- an empty "loading" is not mistaken for "no routines".
			local version = changed:Version()
			local path = "/api/experimental/automation"
			if type(directory) == "string" and directory ~= "" then
				path = path .. "?directory=" .. server:EncodeUri(directory)
			end
			server:Invalidate("/api/experimental/automation")
			for _ = 1, 30 do
				if server:Resource(path, version).status ~= "loading" then
					break
				end
				task.wait(0.1)
			end
			local automations, listErr = Chat.automations(deps, directory, version)
			if listErr ~= nil then
				-- Automations off (403/404) means there is nothing to clean up; anything else is worth showing.
				local lower = string.lower(listErr)
				if not (string.find(lower, "disabled", 1, true) or string.find(lower, "403", 1, true) or string.find(lower, "404", 1, true)) then
					fail(listErr)
				end
				return
			end
			local meta = bot.routineMeta or {}
			for _, automation in automations do
				if type(automation) == "table" then
					local owned = bot.sessionId ~= nil and automation.sessionID == bot.sessionId
					if not owned and type(automation.id) == "string" then
						owned = meta[automation.id] ~= nil
					end
					if owned and type(automation.id) == "string" then
						local deleted, deleteErr = pcall(function()
							return Chat.deleteAutomation(deps, automation.id)
						end)
						if not deleted then
							fail(tostring(deleteErr))
						elseif deleteErr ~= nil then
							fail(deleteErr)
						end
					end
				end
			end
		end)
		if not ok then
			fail(tostring(cleanupErr))
		end
		if bot.owned == true then
			local err = AgentFile.remove(process, bot.agentId)
			if err ~= nil then
				fail(err)
			end
		end
		local nextBots = table.clone(getBots())
		nextBots[bot.id] = nil
		live[bot.id] = nil
		setBots(nextBots)
		setPref("selected", nil)
		if getPrefs().mainBot == bot.id then
			setPref("mainBot", nil)
		end
		server:Invalidate("/api/agent")
		refreshAgents()
	end

	-- The BotRecord is the source of truth: rewrite every bot's files once on load, so a deleted or stale agent file
	-- or MEMORY.md comes back.
	task.spawn(function()
		AgentFile.home(process)
		for id in getBots() do
			writeBot(id)
		end
		server:Invalidate("/api/agent")
		refreshAgents()
	end)

	task.spawn(function()
		while not disposed do
			task.wait(3)
			pcall(reviewMemories)
		end
	end)

	-- Proactive compaction: at 65 % of the window the next turn spends its room on the old history, so the bot folds
	-- it into a summary before the user has to think about it. Never in render, never while a turn runs, and at most
	-- once every 10 minutes per session; 1.13 may not serve /compact (404) and pcall swallows that quietly.
	local lastCompact: { [string]: number } = {}
	task.spawn(function()
		while not disposed do
			task.wait(30)
			for _, bot in getBots() do
				local id = bot.sessionId
				local session = if id ~= nil then sessions:Get(id) else nil
				if id ~= nil and session ~= nil and session.busy ~= true then
					local used, limit = Chat.contextOf(deps, session)
					-- Wall-clock seconds: os.clock() is CPU time and barely moves while the app waits between turns.
					local now = os.time()
					local last = lastCompact[id]
					if limit > 0 and used / limit >= 0.65 and (last == nil or now - last > 600) then
						lastCompact[id] = now
						pcall(function()
							Chat.compact(deps, id :: string)
						end)
					end
				end
			end
		end
	end)

	-- The 12 Hz animation clock only runs while the window has focus. The host reports focus changes; probe the signal
	-- so the plugin also loads on a host without it.
	local focused = true
	local focusSignal = (ctx :: any).FocusChanged
	if focusSignal ~= nil and type(focusSignal.Connect) == "function" then
		pcall(function()
			focusSignal:Connect(function(hasFocus: boolean)
				focused = hasFocus
				if hasFocus then
					local now = tickLive()
					if now.changed or now.busy then
						anim:Fire()
					end
				end
			end)
		end)
	end

	task.spawn(function()
		while not disposed do
			task.wait(1 / 12)
			if focused then
				local any = false
				for _ in getBots() do
					any = true
					break
				end
				if any then
					local now = tickLive()
					-- An idle fleet has nothing to animate: firing here rebuilt every tile at 12 Hz for
					-- a still picture (6-9 ms a tick). Fire only on a change, or while one is busy.
					if now.changed or now.busy then
						anim:Fire()
					end
				end
			end
		end
	end)


	-- Which slot the bot strip gets decides its shape: a wrapped grid in the sidebar, a single sideways row at the
	-- window's bottom. 1.14 added sidebar sections; older builds keep the bottom slot.
	local major, minor = string.match(ctx.contract, "^(%d+)%.(%d+)")
	local has114 = tonumber(major) == 1 and (tonumber(minor) or 0) >= 14

	local view = View.new({
		ctx = ctx,
		server = server,
		toast = toast,
		sessions = sessions,
		panelId = PANEL,
		t = t,
		changed = changed,
		getBots = getBots,
		getPrefs = getPrefs,
		setPref = setPref,
		selectedBot = selectedBot,
		refreshAgents = refreshAgents,
		agentsVersion = function(): number
			return agentsVersion
		end,
		startChat = startChat,
		statusOf = statusOf,
		animVersion = function(): number
			return anim:Version()
		end,
		openChat = openChat,
		updateBot = updateBot,
		models = models,
		animation = animation,
		bumpBot = bumpBot,
		pressBot = pressBot,
		setHover = setHover,
		setBand = setBand,
		clearHover = clearHover,
		hovered = function(): string?
			return hovered
		end,
		createBot = createBot,
		applyBehavior = applyBehavior,
		-- Writes a bot's files now, without the debounced save's wait: the routine editor needs the agent file on
		-- disk before it asks the host for a subagent automation.
		writeAgent = writeFiles,
		removeBot = removeBot,
		gazeFor = gazeFor,
		saveBot = saveBot,
		makeEditable = makeEditable,
		addMemory = addMemory,
		editMemory = editMemory,
		newConversation = newConversation,
		moveChat = moveChat,
		setBotsRoot = setBotsRoot,
		pickDirectory = pickDirectory,
		system = system,
		runRoutine = runRoutine,
		i18n = i18n,
		process = process,
		memoryPath = function(bot: Model.Bot): string
			-- memoryDir already uses the platform's separator ("\" on Windows, "/" on Linux).
			local dir = AgentFile.memoryDir(process, bot.agentId)
			return dir .. (if string.find(dir, "\\", 1, true) then "\\" else "/") .. "MEMORY.md"
		end,
		setMain = setMain,
		isMain = Team.isMain,
		activity = Team.activity,
	})

	Team.init({
		chat = deps,
		getBots = getBots,
		getPrefs = getPrefs,
		saveBot = saveBot,
		addMemory = addMemory,
		editMemory = editMemory,
		createBot = createBot,
		changed = changed,
		models = models,
		colorFor = Avatar.defaultColor,
		notify = function(title: string, description: string)
			toast:Show({ title = title, description = description, variant = "default" })
		end,
	})

	-- The bots' tools on the app's client MCP server. Every call checks who is calling (the bot whose session it is), so
	-- a tool another agent sees cannot reach further than the rules below allow.
	local function addTool(spec: any)
		if type((ctx :: any).AddMcpTool) == "function" then
			ctx:AddMcpTool(spec)
		end
	end
	local function result(text: string?, err: string?): any
		if err ~= nil then
			error(err, 0)
		end
		return text
	end
	addTool({
		name = "bots_list",
		description = "List the user's bots (persistent agents with their own chat): id, name, what each does, whether it is busy, which one is the main bot, and which one you are.",
		inputSchema = { type = "object", properties = {}, additionalProperties = false },
		call = function(_args, context)
			return Team.list(context.sessionId, statusOf)
		end,
	})
	addTool({
		name = "bots_ask",
		description = "Send a message to another bot and get its reply. The bot answers in its own chat with its own memory and skills. Give it the context it needs. If it takes long, its reply is delivered to your chat later.",
		inputSchema = {
			type = "object",
			properties = {
				bot = { type = "string", description = "The bot's id or name, from bots_list." },
				message = { type = "string", description = "What you need from it, with enough context to act alone." },
				wait = { type = "boolean", description = "Wait up to 24 s for the reply (default true). False only sends it; the reply comes to your chat later." },
			},
			required = { "bot", "message" },
			additionalProperties = false,
		},
		call = function(args, context)
			return result(Team.ask(context.sessionId, args.bot, args.message, args.wait ~= false))
		end,
	})
	addTool({
		name = "bots_get",
		description = "Read a bot's settings: description, instructions, model, permission, skills and memories. The main bot may read any bot; others only themselves.",
		inputSchema = {
			type = "object",
			properties = { bot = { type = "string", description = "The bot's id or name." } },
			required = { "bot" },
			additionalProperties = false,
		},
		call = function(args, context)
			local value, err = Team.get(context.sessionId, args.bot)
			if err ~= nil then
				error(err, 0)
			end
			return value
		end,
	})
	addTool({
		name = "bots_update",
		description = "Main bot only: change another bot. Pass only the fields to change. permission may be 'ask' or 'readonly' (full access is the user's decision). skills is a list of skill ids, or \"all\".",
		inputSchema = {
			type = "object",
			properties = {
				bot = { type = "string", description = "The bot's id or name." },
				name = { type = "string" },
				description = { type = "string" },
				instructions = { type = "string", description = "Its whole new system prompt." },
				model = { type = "string", description = "provider/model, or empty for the agent's default." },
				permission = { type = "string", enum = { "ask", "readonly" } },
				skills = { description = "Skill ids it may use, or \"all\"." },
				addMemory = { type = "string", description = "A fact to add. Start with a topic key (editor: ...) to replace the previous fact with that key. A memory the user wrote is kept." },
				removeMemory = { type = "string", description = "The id of a memory to remove, from bots_get. A memory the user wrote is kept." },
			},
			required = { "bot" },
			additionalProperties = false,
		},
		call = function(args, context)
			return result(Team.update(context.sessionId, args))
		end,
	})
	addTool({
		name = "bots_create",
		description = "Main bot only: create a new bot with its own chat. It inherits Build or Plan and starts with permission 'ask' (readonly for Plan).",
		inputSchema = {
			type = "object",
			properties = {
				name = { type = "string" },
				description = { type = "string", description = "What it does, one line." },
				instructions = { type = "string", description = "Its system prompt." },
				base = { type = "string", enum = { "build", "plan" }, description = "Base prompt it inherits: Build or Plan (default build)." },
				avatar = { type = "string", description = "Optional Open Bot Avatar id, such as cat, ghost, rocket." },
			},
			required = { "name" },
			additionalProperties = false,
		},
		call = function(args, context)
			return result(Team.create(context.sessionId, args))
		end,
	})

	if has114 then
		ctx:AddSlot({ id = "bots", at = "sidebar.section", order = 10, render = view.sidebar })
	else
		ctx:AddSlot({ id = "bots", at = "window.bottom", render = view.sidebar })
	end

	ctx:AddPanel({
		id = PANEL,
		title = t("panel.title"),
		description = t("panel.description"),
		-- Not "speech-bubble": that is the chat/session icon, and this tab is a roster of bots.
		icon = "brain",
		-- The New tab card is the menu item below: the title alone, as Terminal and Open file.
		launcher = false,
		order = 20,
		width = 440,
		mobile = { title = t("panel.title"), order = 20, kind = "tab" },
		render = view.panel,
	})

	ctx:AddDialog({
		id = "new",
		title = t("new.title"),
		size = "medium",
		render = view.newDialog,
	})

	ctx:AddDialog({
		id = "fleet",
		title = t("fleet.title"),
		size = "medium",
		render = view.fleet,
	})

	ctx:AddSettingsPage({
		id = "bots",
		title = t("settings.title"),
		description = t("settings.description"),
		icon = "brain",
		entries = {
			{ id = "bots", title = t("settings.bots") },
			{ id = "gallery", title = t("settings.avatars") },
		},
		render = view.settings,
	})

	ctx:AddCommand({
		id = "new",
		title = t("command.new"),
		description = t("new.description"),
		keywords = "bots new create agent",
		run = function()
			ctx:GetService("Dialog"):Open("new")
		end,
	})

	ctx:AddCommand({
		id = "switch",
		title = t("command.switch"),
		description = t("command.switch.description"),
		keywords = "bots switch fleet list all search",
		run = function()
			ctx:GetService("Dialog"):Open("fleet")
		end,
	})

	ctx:AddCommand({
		id = "open",
		title = t("command.open"),
		description = t("command.open.description"),
		keywords = "bots agents adopt",
		bind = "mod+alt+b",
		requiresSession = true,
		run = function()
			layout:OpenPanel(PANEL)
		end,
	})

	ctx:AddMenuItem({
		menu = "session.panel",
		id = "open",
		order = 20,
		title = t("panel.title"),
		icon = "brain",
		keybind = `{ctx.id}.open`,
		opened = function(sessionId: string)
			return layout:PanelState(PANEL, sessionId) ~= "closed"
		end,
		run = function()
			layout:OpenPanel(PANEL)
		end,
	})
end)
