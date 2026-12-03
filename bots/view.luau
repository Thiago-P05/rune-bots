--!strict
-- The Bots UI: the icon-only animated bots in the left sidebar, the new-bot dialog and the settings page.
-- The per-bot settings panel is panel.luau. Chat lives in the main OpenCode session view (Layout:OpenSession).

local ui = require("@opencode/ui")
local Model = require("./model")
local Chat = require("./chat")
local Sprite = require("./sprite")
local Avatar = require("./avatar")
local Panel = require("./panel")
local Workspace = require("./workspace")

local V = {}

local deps: any = nil

local HEAD: any = table.freeze({ w = "full", h = 52, px = 12, gap = 10, align = "center" })
local ROOT: any = table.freeze({ grow = 1, h = "full", minH = 0 })

-- Icon-only tiles: the avatar is the whole target, so it runs larger than a normal sidebar icon. The numbers are the
-- avatar's own size; the tile adds a 2-point pad for the pointer's sake (the tile has no plate of its own).
local SIZES: { [string]: number } = { small = 32, medium = 48, large = 60 }

type Draft = { avatar: string, material: string, color: string, model: string, permission: string, base: string, busy: boolean }
local draft: Draft = { avatar = "cat", material = "solid", color = "#f8a01c", model = "", permission = "ask", base = "build", busy = false }
local draftEditors: { name: any, description: any, instructions: any }? = nil
local rootEditor: any = nil

local function folderPicker(): boolean
	local ok, workspace = pcall(function()
		return deps.ctx:GetService("Workspace")
	end)
	if not ok or workspace == nil then
		return false
	end
	return type((workspace :: any).PickDirectoryAsync) == "function"
end

-- The order the sidebar and the fleet list read in: the main bot first, then the ones used most recently, then
-- oldest first. A capped section hides the tail, so what it hides has to be what the user is least likely to want;
-- "newest last" would hide a bot the moment it is created.
local function sortedBots(): { Model.Bot }
	local list: { Model.Bot } = {}
	for _, bot in deps.getBots() do
		table.insert(list, bot)
	end
	local recent = deps.getPrefs().recent or {}
	local rank: { [string]: number } = {}
	for index, id in recent do
		rank[id] = index
	end
	local function place(id: string): number
		return rank[id] or (#recent + 1)
	end
	table.sort(list, function(a: Model.Bot, b: Model.Bot): boolean
		local aMain = if deps.isMain(a) then 0 else 1
		local bMain = if deps.isMain(b) then 0 else 1
		if aMain ~= bMain then
			return aMain < bMain
		end
		local aRank = place(a.id)
		local bRank = place(b.id)
		if aRank ~= bRank then
			return aRank < bRank
		end
		local aAt = a.createdAt or 0
		local bAt = b.createdAt or 0
		if aAt ~= bAt then
			return aAt < bAt
		end
		local aName = a.name or a.id or ""
		local bName = b.name or b.id or ""
		if aName ~= bName then
			return aName < bName
		end
		return (a.id or "") < (b.id or "")
	end)
	return list
end

-- Older or hand-edited records may lack the look fields: fall back to the same rig and palette the new-bot dialog uses.
local function avatarAndColor(bot: Model.Bot): (string, string)
	local avatarId = bot.avatarId or "cat"
	return avatarId, bot.color or Avatar.defaultColor(avatarId)
end

-- One bot: the animated avatar and nothing else (name in the tooltip). A grid of hover cells over it lets the eyes
-- follow the pointer, since Rune reports only enter and leave. The grid reaches past the tile (a negative pin, no layout
-- space) so the bot notices the pointer in the space around it, not only on its own pixels. Press opens its session.
local CELLS_X = { -1, -0.5, 0, 0.5, 1 }
local CELLS_Y = { -1, 0, 1 }

-- Set while drawing the preview in Settings: nothing in it reacts (no press, no hover, no animation), so looking at it
-- never opens a chat or makes a session.
local preview = false

--- A handler, or nothing while drawing the preview.
local function act<T>(fn: T): T?
	return if preview then nil else fn
end

--- A tile for the Settings preview: the same box and star, a still avatar, and nothing to press or hover.
local function stillTile(bot: Model.Bot, size: number, master: boolean): UiNode
	local avatarId, color = avatarAndColor(bot)
	local children: { UiNode } = {
		Sprite.node({ key = "sprite", avatar = avatarId, material = bot.material or "solid", color = color, state = "idle", age = 0, size = size, t = 0, still = true, pad = 2, zoom = 1.1, label = bot.name }),
	}
	if master then
		local badge = if size >= 60 then 14 elseif size <= 32 then 10 else 12
		table.insert(children, ui.box({ key = "master", pin = { top = 0, right = 0 }, w = badge, h = badge, align = "center", justify = "center" }, {
			ui.icon("star", { size = badge - 3, color = "text-strong" }),
		}))
	end
	return ui.frame({ key = bot.id, w = size + 4, h = size + 4, help = bot.name, label = bot.name }, children)
end

local function botTile(view: any, bot: Model.Bot, size: number, order: { string }, master: boolean): UiNode
	if preview then
		return stillTile(bot, size, master)
	end
	local state, age, blend = deps.animation(bot)
	local follow = deps.getPrefs().followPointer ~= false
	local press = view:Handler(function()
		deps.bumpBot(bot.id)
		deps.openChat(bot)
	end)
	local overlay: { UiNode } = {}
	if follow then
		local rows: { UiNode } = {}
		for _, gy in CELLS_Y do
			local cells: { UiNode } = {}
			for _, gx in CELLS_X do
				table.insert(cells, ui.box({
					key = tostring(gx) .. ":" .. tostring(gy),
					grow = 1,
					h = "full",
					onHover = view:Handler(function(event: UiEvent)
						if event.entered then
							-- Looking down tips the view below the body, where the stacked slices show their backs: keep it shallow.
							deps.setHover(bot.id, gx, if gy > 0 then 0.3 else gy * 0.8)
						else
							deps.clearHover(bot.id)
						end
					end),
				}))
			end
			table.insert(rows, ui.row({ key = "r" .. tostring(gy), grow = 1, w = "full" }, cells))
		end
		table.insert(overlay, ui.col({ key = "cells", pin = { left = 0, right = 0, top = 0, bottom = 0 } }, rows))
	end
	local avatarId, color = avatarAndColor(bot)
	local sprite = Sprite.node({
		key = "sprite",
		avatar = avatarId,
		material = bot.material or "solid",
		color = color,
		state = state,
		age = age,
		blend = blend,
		gaze = deps.gazeFor(bot, order),
		size = size,
		t = os.clock(),
		pad = 2,
		-- Fill the tile with the art: the drawing floats in a margin of its own inside the SVG, which reads as empty
		-- space under the bot. Drawing 1.1x and clipping that margin fixes it without touching a pose.
		zoom = 1.1,
		label = bot.name,
	})
	local children: { UiNode } = { sprite }
	-- The avatar's own working pose is intentionally subtle; a pulsing dot makes busy
	-- visible at sidebar sizes without changing the vendored Open Bot Avatar motion.
	if state == "thinking" or state == "working" then
		local dot = if size >= 60 then 8 elseif size <= 32 then 5 else 6
		local pulse = 0.45 + 0.55 * (0.5 + 0.5 * math.sin(os.clock() * 5.5))
		table.insert(children, ui.box({
			key = "busy",
			pin = { bottom = 0, right = 0 },
			w = dot,
			h = dot,
			radius = dot / 2,
			fill = if state == "thinking" then "status-warning" else "accent",
			opacity = pulse,
			help = deps.t("status." .. state),
		}))
	end
	for _, node in overlay do
		table.insert(children, node)
	end
	-- The master bot carries a small star at the tile's top-right, the one mark the sidebar adds. It is pinned (it takes
	-- no layout space) and repeats the tile's press, so the corner is still part of the bot.
	if master then
		local badge = if size >= 60 then 14 elseif size <= 32 then 10 else 12
		table.insert(children, ui.box({
			key = "master",
			pin = { top = 0, right = 0 },
			w = badge,
			h = badge,
			align = "center",
			justify = "center",
			onPress = press,
			help = deps.t("team.main"),
			label = deps.t("team.main"),
		}, { ui.icon("star", { size = badge - 3, color = "text-strong" }) }))
	end
	-- No fill, no border and no hover plate: the avatar itself is the row and floats on the sidebar. The pointer's
	-- feedback is the gaze (the eyes follow it) and the tooltip.
	-- Fixed to the sprite's own box: the hover grid reaches past it (a negative pin), and an auto-sized frame would
	-- grow to the grid and leave a hole in the row around each bot.
	local box = size + 4
	return ui.frame({
		key = bot.id,
		w = box,
		h = box,
		help = bot.name,
		label = bot.name,
		onPress = press,
		onHover = view:Handler(function(event: UiEvent)
			if not event.entered then
				deps.setHover(nil)
			elseif not follow then
				deps.setHover(bot.id, 0, 0)
			end
		end),
	}, children)
end

-------------------------------------------------------------------------------------------------------------------------
-- Many bots: four ways to share a narrow sidebar, chosen in Settings (`sidebarLayout`).

-- "strip" (one sideways row) was dropped in 0.5.2: it cut bots off at the edge. A saved "strip" falls back to the default.
local LAYOUTS = { "awake", "grid", "pack", "teams" }
local LAYOUT_SET: { [string]: boolean } = { awake = true, grid = true, pack = true, teams = true }
-- The grid: at most GRID_COLS by GRID_ROWS cells of tiles a little smaller than the row's; past that the last cell is a
-- "+N" that opens the full list.
local GRID_COLS = 3
local GRID_ROWS = 3
-- Pinned bots (`bot.pinned`, toggled in the full list or in the bot's panel) are the ones the user wants big: every
-- layout shows them at full size, ahead of the rest.
local function isPinned(bot: Model.Bot): boolean
	return (bot :: any).pinned == true
end
local DEFAULT_LAYOUT = "awake"
-- Awake and asleep: how many bots stay full size, and how many sleeping heads the bunk shows before "+N".
local AWAKE = 3
local BUNK_MAX = 14
-- The pack and the teams: how many faces a closed stack shows.
local STACK_MAX = 4

-- Panel-local state of the sidebar (not persisted): the pack spread out, the teams opened.
local packOpen = false
local openTeams: { [string]: boolean } = {}

local function needsYou(state: string): boolean
	return state == "waiting" or state == "blocked"
end
local function isBusy(state: string): boolean
	return state == "thinking" or state == "working"
end

--- A small face: still and dimmed while it sleeps, awake (animated, full opacity) under the pointer or while busy.
local function miniFace(view: any, bot: Model.Bot, mini: number, order: { string }, opts: { keyPrefix: string?, bright: boolean? }): UiNode
	local hovered = not preview and deps.hovered() == bot.id
	local state, age, blend = "idle", 0, nil
	if not preview then
		state, age, blend = deps.animation(bot)
	end
	local awake = hovered or isBusy(state) or needsYou(state)
	local avatarId, color = avatarAndColor(bot)
	local children: { UiNode } = {
		Sprite.node({
			key = "sprite",
			avatar = avatarId,
			material = bot.material or "solid",
			color = color,
			state = if awake then state else "idle",
			age = if awake then age else 0,
			blend = if awake then blend else nil,
			gaze = if awake then deps.gazeFor(bot, order) else nil,
			size = mini,
			t = if awake then os.clock() else 0,
			still = not awake,
			pad = 1,
			zoom = 1.1,
			label = bot.name,
		}),
	}
	if needsYou(state) then
		table.insert(children, ui.box({ key = "needs", pin = { top = 0, right = 0 }, w = 6, h = 6, radius = 3, fill = "status-warning" }))
	end
	return ui.frame({
		key = (opts.keyPrefix or "m:") .. bot.id,
		w = mini + 2,
		h = mini + 2,
		opacity = if awake or opts.bright == true then 1 else 0.55,
		help = bot.name,
		label = bot.name,
		onPress = act(view:Handler(function()
			deps.bumpBot(bot.id)
			deps.openChat(bot)
		end)),
		onHover = act(view:Handler(function(event: UiEvent)
			if event.entered then
				deps.setHover(bot.id, 0, 0)
			else
				deps.setHover(nil)
			end
		end)),
	}, children)
end

--- Faces overlapped like a hand of cards, the first on top. Pressing the stack runs `onPress`.
local function stack(view: any, bots: { Model.Bot }, mini: number, key: string, help: string, onPress: () -> ()): UiNode
	local count = math.min(#bots, STACK_MAX)
	local step = math.floor(mini * 0.7 + 0.5)
	local w = mini + 2 + step * math.max(0, count - 1)
	local faces: { UiNode } = {}
	-- The host paints earlier pinned siblings over later ones, so the first face goes first to sit on top.
	for i = 1, count do
		local bot = bots[i]
		local avatarId, color = avatarAndColor(bot)
		table.insert(faces, ui.box({ key = "f:" .. bot.id, pin = { left = (i - 1) * step, top = 0 }, w = mini + 2, h = mini + 2, radius = (mini + 2) / 2, fill = "surface-1" }, {
			Sprite.node({ key = "sprite", avatar = avatarId, material = bot.material or "solid", color = color, state = "idle", age = 0, size = mini, t = 0, still = true, pad = 1, zoom = 1.1, label = bot.name }),
		}))
	end
	-- A frame, not a box: pinned children sit relative to the nearest frame.
	local parts: { UiNode } = { ui.frame({ key = "faces", w = w, h = mini + 2 }, faces) }
	if #bots > count then
		table.insert(parts, ui.text("+" .. tostring(#bots - count), { key = "more", size = 11, color = "text-weak", noWrap = true }))
	end
	return ui.row({ key = key, gap = 4, align = "center", radius = 6, hover = if preview then nil else "surface-hover", px = 2, role = "button", label = help, help = help, onPress = act(view:Handler(onPress)) }, parts)
end

-- Awake and asleep: the main bot, the ones that need you and the ones at work stay full size; the rest sleep in a bunk
-- of small still heads that wake under the pointer. Nothing scrolls and the section's height barely moves: a bot that
-- starts working climbs out of the bunk on its own.
local function awakeBody(view: any, list: { Model.Bot }, size: number, gap: number, order: { string }, isMaster: (Model.Bot) -> boolean, allChip: () -> UiNode): { UiNode }
	local function rank(bot: Model.Bot): number
		if isMaster(bot) or isPinned(bot) then
			return 0
		end
		local state = if preview then "idle" else deps.statusOf(bot)
		return if needsYou(state) then 1 elseif isBusy(state) then 2 else 3
	end
	local ranked = {}
	for index, bot in list do
		table.insert(ranked, { bot = bot, index = index, rank = rank(bot) })
	end
	table.sort(ranked, function(a, b): boolean
		if a.rank ~= b.rank then
			return a.rank < b.rank
		end
		return a.index < b.index
	end)
	-- Pinned bots never sleep, even past AWAKE; the row wraps when they outnumber its width.
	local keep = AWAKE
	local firsts = 0
	for _, entry in ranked do
		if entry.rank == 0 then
			firsts += 1
		end
	end
	keep = math.max(keep, firsts)
	local awakeIds: { [string]: boolean } = {}
	local tiles: { UiNode } = {}
	for i = 1, math.min(keep, #ranked) do
		local bot = ranked[i].bot
		awakeIds[bot.id] = true
		table.insert(tiles, botTile(view, bot, size, order, isMaster(bot)))
	end
	local sleepers: { Model.Bot } = {}
	for _, bot in list do
		if not awakeIds[bot.id] then
			table.insert(sleepers, bot)
		end
	end
	-- With nobody asleep (everyone pinned, or a small fleet) the chevron moves up to the end of the awake row.
	if #sleepers == 0 then
		table.insert(tiles, allChip())
	end
	local rows: { UiNode } = { ui.row({ key = "awake", w = "full", gap = gap, px = 6, pt = 2, wrap = true, align = "center" }, tiles) }
	if #sleepers > 0 then
		local mini = if size >= 60 then 22 elseif size <= 32 then 16 else 18
		local heads: { UiNode } = {}
		for i = 1, math.min(BUNK_MAX, #sleepers) do
			table.insert(heads, miniFace(view, sleepers[i], mini, order, {}))
		end
		if #sleepers > BUNK_MAX then
			table.insert(heads, ui.text("+" .. tostring(#sleepers - BUNK_MAX), { key = "more", size = 11, color = "text-weak", noWrap = true }))
		end
		table.insert(rows, ui.row({ key = "bunk", w = "full", px = 8, pt = 4, pb = 2, gap = 6, align = "center" }, {
			ui.row({ key = "heads", grow = 1, minW = 0, gap = 3, wrap = true, align = "center" }, heads),
			allChip(),
		}))
	end
	return rows
end

-- The grid: pinned bots in a full-size row on top, then everyone else in at most GRID_COLS x GRID_ROWS slightly smaller
-- cells, in order of use. The last cell always opens All bots: "+N" when bots are left out, a chevron otherwise (also
-- when every bot is pinned, so the list that unpins them stays one press away). The section never scrolls and never
-- grows past three rows.
local function gridBody(view: any, list: { Model.Bot }, size: number, gap: number, order: { string }, isMaster: (Model.Bot) -> boolean, openAll: () -> ()): { UiNode }
	local rows: { UiNode } = {}
	local pinnedTiles: { UiNode } = {}
	local loose: { Model.Bot } = {}
	for _, bot in list do
		if isPinned(bot) then
			table.insert(pinnedTiles, botTile(view, bot, size, order, isMaster(bot)))
		else
			table.insert(loose, bot)
		end
	end
	local cell = math.floor(size * 0.8 + 0.5)
	local room = GRID_COLS * GRID_ROWS
	local shown = if #loose >= room then room - 1 else #loose
	local cells: { UiNode } = {}
	for i = 1, shown do
		table.insert(cells, botTile(view, loose[i], cell, order, isMaster(loose[i])))
	end
	local more = #loose - shown
	local help = deps.t("fleet.title")
	local tail = ui.box({
		key = "more",
		w = cell + 4,
		h = cell + 4,
		radius = 8,
		fill = if more > 0 then (if preview then "surface-1" else "surface-2") else nil,
		hover = if preview then nil else "surface-hover",
		align = "center",
		justify = "center",
		role = "button",
		label = help,
		help = help,
		onPress = act(view:Handler(openAll)),
	}, {
		if more > 0
			then ui.text("+" .. tostring(more), { key = "n", size = 12, weight = "semibold", color = "text-weak", noWrap = true })
			else ui.icon("chevron-right", { key = "n", size = 16, color = "text-weak" }),
	})
	-- Everyone pinned: the chevron closes the pinned row rather than sitting on a row of its own.
	if #loose == 0 and #pinnedTiles > 0 then
		table.insert(pinnedTiles, tail)
	else
		table.insert(cells, tail)
	end
	if #pinnedTiles > 0 then
		table.insert(rows, ui.row({ key = "pinned", w = "full", gap = gap, px = 6, pt = 2, wrap = true, align = "center" }, pinnedTiles))
	end
	for i = 1, #cells, GRID_COLS do
		local line: { UiNode } = {}
		for j = i, math.min(i + GRID_COLS - 1, #cells) do
			table.insert(line, cells[j])
		end
		table.insert(rows, ui.row({ key = "grid" .. tostring((i - 1) // GRID_COLS), w = "full", gap = gap, px = 6, pt = 2, align = "center" }, line))
	end
	return rows
end

-- The pack: the main bot (and any pinned bot) at full size and everyone else in one stack of faces. Pressing the stack
-- spreads the pack into a full row (scrolling sideways); the chevron gathers it again.
local function packBody(view: any, list: { Model.Bot }, size: number, gap: number, order: { string }, isMaster: (Model.Bot) -> boolean, allChip: () -> UiNode): { UiNode }
	local leads: { Model.Bot } = {}
	local rest: { Model.Bot } = {}
	for _, bot in list do
		if isMaster(bot) or isPinned(bot) then
			table.insert(leads, bot)
		else
			table.insert(rest, bot)
		end
	end
	if #leads == 0 then
		table.insert(leads, table.remove(rest, 1) :: Model.Bot)
	end
	-- One lead shares its row with the pack; several (pinned bots) get a wrapped row of their own above it, so the pack
	-- is never pushed off the sidebar's edge.
	local rows: { UiNode } = {}
	local leadTiles: { UiNode } = {}
	for _, bot in leads do
		table.insert(leadTiles, botTile(view, bot, size, order, isMaster(bot)))
	end
	local strip: { UiNode } = leadTiles
	if #leads > 1 then
		-- Everyone pinned is the one case with no rest: the chevron into All bots closes this same row, so it must
		-- be added before the row is placed. A node can only be placed once, so the row is built here.
		if #rest == 0 then
			table.insert(leadTiles, allChip())
		end
		table.insert(rows, ui.row({ key = "leads", w = "full", gap = gap, px = 6, pt = 2, wrap = true, align = "center" }, leadTiles))
		strip = {}
	end
	if #rest > 0 then
		if packOpen and not preview then
			local tiles: { UiNode } = {}
			for _, bot in rest do
				table.insert(tiles, botTile(view, bot, size, order, isMaster(bot)))
			end
			table.insert(strip, ui.row({ key = "spread", grow = 1, minW = 0, gap = gap, align = "center", scrollX = true }, tiles))
			table.insert(strip, ui.iconButton({
				key = "gather",
				icon = "chevron-left",
				label = deps.t("sidebar.pack.close"),
				help = deps.t("sidebar.pack.close"),
				variant = "ghost",
				size = "small",
				onPress = view:Handler(function()
					packOpen = false
					deps.changed:Fire()
				end),
			}))
		else
			table.insert(strip, stack(view, rest, math.floor(size * 0.72 + 0.5), "pack", deps.t("sidebar.pack.open"), function()
				packOpen = true
				deps.changed:Fire()
			end))
			table.insert(strip, ui.spacer())
			table.insert(strip, allChip())
		end
	elseif #leads == 1 then
		table.insert(strip, ui.spacer())
		table.insert(strip, allChip())
	end
	if #strip > 0 then
		table.insert(rows, ui.row({ key = "strip", w = "full", gap = gap, px = 6, pt = 2, align = "center" }, strip))
	end
	return rows
end

-- Teams: every bot belongs to a leader (its `leader`, set in its panel, or the main bot). Each leader is a row with
-- its squad as a small stack; pressing the stack opens the team under it.
local function teamsBody(view: any, list: { Model.Bot }, size: number, gap: number, order: { string }, isMaster: (Model.Bot) -> boolean, allChip: () -> UiNode): { UiNode }
	local byId: { [string]: Model.Bot } = {}
	local master = list[1]
	for _, bot in list do
		byId[bot.id] = bot
		if isMaster(bot) then
			master = bot
		end
	end
	local function leaderOf(bot: Model.Bot): string?
		local leader = (bot :: any).leader
		if type(leader) == "string" and byId[leader] ~= nil and leader ~= bot.id then
			return leader
		end
		return nil
	end
	local leaderIds: { [string]: boolean } = { [master.id] = true }
	for _, bot in list do
		local leader = leaderOf(bot)
		if leader then
			leaderIds[leader] = true
		end
	end
	local teams: { [string]: { Model.Bot } } = {}
	for _, bot in list do
		if not leaderIds[bot.id] then
			local leader = leaderOf(bot)
			local into = if leader and leaderIds[leader] then leader else master.id
			teams[into] = teams[into] or {}
			table.insert(teams[into], bot)
		end
	end
	local mini = if size >= 60 then 24 elseif size <= 32 then 16 else 20
	local rows: { UiNode } = {}
	for _, leader in list do
		if leaderIds[leader.id] then
			-- A pinned member stands at full size beside its leader instead of hiding in the squad's stack.
			local parts: { UiNode } = { botTile(view, leader, size, order, isMaster(leader)) }
			local squad: { Model.Bot } = {}
			for _, bot in teams[leader.id] or {} do
				if isPinned(bot) then
					table.insert(parts, botTile(view, bot, size, order, isMaster(bot)))
				else
					table.insert(squad, bot)
				end
			end
			local open = not preview and openTeams[leader.id] == true and #squad > 0
			if #squad > 0 then
				local help = deps.t(if open then "sidebar.team.close" else "sidebar.team.open", { name = leader.name })
				local function toggle()
					openTeams[leader.id] = not open
					deps.changed:Fire()
				end
				if open then
					table.insert(parts, ui.iconButton({ key = "close", icon = "chevron-down", label = help, help = help, variant = "ghost", size = "small", onPress = view:Handler(toggle) }))
				else
					table.insert(parts, stack(view, squad, mini, "squad", help, toggle))
				end
			end
			-- The first team's row ends with the chevron into All bots.
			if #rows == 0 then
				table.insert(parts, ui.spacer())
				table.insert(parts, allChip())
			end
			table.insert(rows, ui.row({ key = "lead:" .. leader.id, w = "full", gap = gap, px = 6, pt = 2, wrap = true, align = "center" }, parts))
			if open then
				local faces: { UiNode } = {}
				for _, bot in squad do
					table.insert(faces, miniFace(view, bot, math.floor(size * 0.66 + 0.5), order, { keyPrefix = "t:", bright = true }))
				end
				table.insert(rows, ui.row({ key = "team:" .. leader.id, w = "full", pl = 18, pr = 6, pt = 2, gap = 4, wrap = true, align = "center" }, faces))
			end
		end
	end
	return rows
end

local layoutBody -- defined below, shared by the sidebar and the Settings preview

local function sidebar(view: any, _props: SlotProps): UiNode?
	deps.animVersion()
	deps.changed:Version()
	local list = sortedBots()
	local prefs = deps.getPrefs()
	local size = SIZES[prefs.sidebarSize or "medium"] or SIZES.medium
	local dialog = deps.ctx:GetService("Dialog")
	local order: { string } = {}
	for _, bot in list do
		table.insert(order, bot.id)
	end
	local tiles: { UiNode } = {}
	-- A fleet with no explicit main (or freshly recreated bots) still has a face for the role: the oldest bot wears
	-- the star until the Team tab names another one.
	local mainId = prefs.mainBot
	local fallbackMain = if mainId == nil and #list > 0 then list[1].id else nil
	for _, bot in list do
		local master = deps.isMain(bot) or (fallbackMain ~= nil and bot.id == fallbackMain)
		table.insert(tiles, botTile(view, bot, size, order, master))
	end
	if #list == 0 then
		table.insert(tiles, ui.button({
			key = "add",
			icon = "plus",
			text = deps.t("sidebar.add"),
			variant = "ghost",
			onPress = view:Handler(function()
				dialog:Open("new")
			end),
		}))
	end
	-- The eyes follow the pointer across the whole bots section, not only on a tile: one grid behind everything,
	-- pinned to the section (it takes no room of its own), so the spaces around and between the bots count too.
	local bandRows: { UiNode } = {}
	if prefs.followPointer ~= false and #tiles > 0 then
		for _, gy in CELLS_Y do
			local cells: { UiNode } = {}
			for _, gx in CELLS_X do
				table.insert(cells, ui.box({
					key = "b" .. tostring(gx) .. ":" .. tostring(gy),
					grow = 1,
					h = "full",
					onHover = view:Handler(function(event: UiEvent)
						local key = "b" .. tostring(gx) .. ":" .. tostring(gy)
						if event.entered then
							deps.setBand(gx, if gy > 0 then 0.3 else gy * 0.7, key)
						else
							deps.setBand(nil, nil, key)
						end
					end),
				}))
			end
			table.insert(bandRows, ui.row({ key = "br" .. tostring(gy), grow = 1, w = "full" }, cells))
		end
	end
	local gap = if size >= 60 then 6 else 4
	local layout = if LAYOUT_SET[prefs.sidebarLayout or ""] then prefs.sidebarLayout else DEFAULT_LAYOUT
	local body = if #list == 0
		then { ui.row({ key = "strip", w = "full", gap = 4, px = 6, pt = 2, align = "center" }, tiles) }
		else layoutBody(view, list, layout, size, gap, order, fallbackMain)
	local children: { UiNode } = {
		if #bandRows > 0 then ui.col({ key = "band", pin = { left = 0, right = 0, top = 0, bottom = 0 } }, bandRows) else ui.box({ key = "band", w = 0, h = 0 }),
		ui.text(deps.t("sidebar.title"), { key = "title", size = 11, weight = "semibold", color = "text-weaker", px = 10, pt = 4 }),
	}
	for _, node in body do
		table.insert(children, node)
	end
	return ui.col({ key = "bots", w = "full", gap = 0 }, children)
end

--- The bots section's rows for one layout. Shared by the sidebar and by the preview in Settings (`preview` set).
function layoutBody(view: any, list: { Model.Bot }, layout: string, size: number, gap: number, order: { string }, fallbackMain: string?): { UiNode }
	local function isMaster(bot: Model.Bot): boolean
		return (not preview and deps.isMain(bot)) or (fallbackMain ~= nil and bot.id == fallbackMain)
	end
	local function openFleet()
		deps.ctx:GetService("Dialog"):Open("fleet")
	end
	local function allChip(): UiNode
		return ui.iconButton({
			key = "all",
			icon = "chevron-right",
			label = deps.t("fleet.title"),
			help = deps.t("fleet.title"),
			variant = "ghost",
			size = "small",
			onPress = act(view:Handler(openFleet)),
		})
	end
	-- Every layout keeps exactly one way into All bots (the chevron, or the grid's last cell), whatever is pinned: that
	-- list is where bots are unpinned and created.
	if layout == "grid" then
		return gridBody(view, list, size, gap, order, isMaster, openFleet)
	elseif layout == "pack" then
		return packBody(view, list, size, gap, order, isMaster, allChip)
	elseif layout == "teams" then
		return teamsBody(view, list, size, gap, order, isMaster, allChip)
	end
	return awakeBody(view, list, size, gap, order, isMaster, allChip)
end

-- The preview in Settings: the chosen layout drawn with the user's bots, topped up with sample ones to a fleet of
-- PREVIEW_FLEET so the many-bots behaviour shows.
local PREVIEW_FLEET = 12
local PREVIEW_AVATARS = { "ghost", "rocket", "bunny", "brain", "star", "cloud", "mug", "sprout", "shield", "witch_hat", "controller", "cat" }

local function previewFleet(): ({ Model.Bot }, string)
	local list: { Model.Bot } = {}
	local main: Model.Bot? = nil
	local pins = 0
	for _, bot in sortedBots() do
		if #list >= PREVIEW_FLEET then
			break
		end
		table.insert(list, bot)
		if main == nil and deps.isMain(bot) then
			main = bot
		end
		if (bot :: any).pinned == true then
			pins = 2
		end
	end
	-- Two samples pinned when the user has pinned none, so the preview shows what a pin does; never the first bot,
	-- which already wears the star.
	local i = 0
	while #list < PREVIEW_FLEET do
		local pin = #list > 0 and pins < 2
		if pin then
			pins += 1
		end
		table.insert(list, {
			id = "preview-" .. tostring(i),
			name = deps.t("settings.preview.sample", { n = i + 1 }),
			avatarId = PREVIEW_AVATARS[i % #PREVIEW_AVATARS + 1],
			material = "solid",
			pinned = if pin then true else nil,
		} :: any)
		i += 1
	end
	return list, (main or list[1]).id
end

local function layoutPreview(view: any, layout: string): UiNode
	local prefs = deps.getPrefs()
	local size = SIZES[prefs.sidebarSize or "medium"] or SIZES.medium
	local gap = if size >= 60 then 6 else 4
	local list, mainId = previewFleet()
	local order: { string } = {}
	for _, bot in list do
		table.insert(order, bot.id)
	end
	preview = true
	local ok, body = pcall(layoutBody, view, list, layout, size, gap, order, mainId)
	preview = false
	if not ok then
		error(body)
	end
	local children: { UiNode } = {
		ui.text(deps.t("sidebar.title"), { key = "title", size = 11, weight = "semibold", color = "text-weaker", px = 10, pt = 6 }),
	}
	for _, node in body do
		table.insert(children, node)
	end
	return ui.col({ key = "preview", w = 232, gap = 0, pb = 8, radius = 10, fill = "surface-2", border = "border-weak" }, children)
end

local function newDialog(view: any, _props: DialogProps): UiNode?
	deps.animVersion()
	deps.changed:Version()
	if draftEditors == nil then
		draftEditors = { name = deps.ctx:CreateEditor(""), description = deps.ctx:CreateEditor(""), instructions = deps.ctx:CreateEditor("") }
	end
	local editors = draftEditors :: { name: any, description: any, instructions: any }
	local dialog = deps.ctx:GetService("Dialog")
	return ui.col({ gap = 12, pad = 18 }, {
		ui.row({ gap = 14, align = "center" }, {
			Sprite.node({ key = "preview", avatar = draft.avatar, material = draft.material, color = draft.color, state = "idle", age = 0, size = 64, t = os.clock(), pad = 4 }),
			ui.col({ grow = 1, gap = 4 }, {
				ui.text(deps.t("new.title"), { size = 15, weight = "semibold", color = "text-strong" }),
				ui.text(deps.t("new.description"), { size = 12, color = "text-weak", wrap = true }),
			}),
		}),
		ui.field({ key = "name", editor = editors.name, placeholder = deps.t("config.name") }),
		ui.field({ key = "description", editor = editors.description, placeholder = deps.t("config.description") }),
		Panel.multilineField(view, "instructions", editors.instructions, 96, deps.t("config.instructions.placeholder")),
		Panel.avatarGrid(view, draft.avatar, draft.material, draft.color, function(id: string)
			draft.avatar = id
			draft.color = Avatar.defaultColor(id)
			deps.changed:Fire()
		end),
		Panel.materialChips(view, draft.material, function(material: string)
			draft.material = material
			deps.changed:Fire()
		end),
		Panel.swatches(view, draft.color, function(hex: string)
			draft.color = hex
			deps.changed:Fire()
		end),
		ui.row({ gap = 8, align = "center" }, {
			ui.text(deps.t("new.base"), { size = 12, color = "text-weak" }),
			ui.select({
				key = "base",
				value = draft.base,
				options = {
					{ value = "build", label = deps.t("new.base.build") },
					{ value = "plan", label = deps.t("new.base.plan") },
				},
				onChange = view:Handler(function(event: UiEvent)
					local previous = draft.base
					draft.base = event.value or "build"
					if draft.base == "plan" then
						draft.permission = "readonly"
					elseif previous == "plan" and draft.permission == "readonly" then
						draft.permission = "ask"
					end
					deps.changed:Fire()
				end),
			}),
			ui.select({
				key = "model",
				value = draft.model,
				options = Panel.modelOptions(),
				grow = 1,
				onChange = view:Handler(function(event: UiEvent)
					draft.model = event.value or ""
					deps.changed:Fire()
				end),
			}),
			ui.select({
				key = "permission",
				value = draft.permission,
				options = Panel.permissionOptions(),
				onChange = view:Handler(function(event: UiEvent)
					draft.permission = event.value or "ask"
					deps.changed:Fire()
				end),
			}),
		}),
		ui.row({ gap = 8, justify = "end" }, {
			ui.button({
				text = if draft.busy then deps.t("new.creating") else deps.t("new.create"),
				variant = "primary",
				loading = draft.busy,
				onPress = view:Handler(function()
					local name = Model.trim(editors.name:Text())
					if name == "" then
						deps.toast:Show({ title = deps.t("toast.error"), description = deps.t("new.nameRequired"), variant = "error" })
						return
					end
					if draft.busy then
						return
					end
					draft.busy = true
					deps.changed:Fire()
					local made = deps.createBot({
						name = name,
						description = Model.oneLine(editors.description:Text()),
						instructions = Model.trim(editors.instructions:Text()),
						model = draft.model,
						permission = draft.permission,
						base = draft.base,
						avatarId = draft.avatar,
						color = draft.color,
						material = draft.material,
					})
					draft.busy = false
					deps.changed:Fire()
					if made ~= nil then
						editors.name:SetText("")
						editors.description:SetText("")
						editors.instructions:SetText("")
						dialog:Close()
						deps.openChat(made)
					end
				end),
			}),
		}),
	})
end

-- The fleet list: every bot, searchable, one press from its chat. The sidebar is an access strip and stays capped, so
-- this is where "all of them" lives — and the only path to a bot the strip does not show.
local fleetEditor: any = nil

local function fleet(view: any, _props: DialogProps): UiNode?
	deps.animVersion()
	deps.changed:Version()
	if fleetEditor == nil then
		fleetEditor = deps.ctx:CreateEditor("")
		fleetEditor.Changed:Connect(function()
			deps.changed:Fire()
		end)
	end
	local query = string.lower(Model.trim(fleetEditor:Text()))
	local dialog = deps.ctx:GetService("Dialog")
	local rows: { UiNode } = {}
	for _, bot in sortedBots() do
		local hay = string.lower((bot.name or "") .. " " .. (bot.description or "") .. " " .. (bot.agentId or ""))
		if query == "" or string.find(hay, query, 1, true) ~= nil then
			local status = deps.statusOf(bot)
			local faceAvatar, faceColor = avatarAndColor(bot)
			local children: { UiNode } = {
				Sprite.node({ key = "face", avatar = faceAvatar, material = bot.material or "solid", color = faceColor, state = "idle", age = 0, size = 30, t = 0, still = true, label = bot.name }),
				ui.col({ key = "text", grow = 1, gap = 1, minW = 0 }, {
					ui.text(bot.name, { key = "name", size = 13, weight = "medium", color = "text-strong", noWrap = true, truncate = true }),
					ui.text(deps.t("status." .. status), { key = "status", size = 11, color = "text-weaker", noWrap = true }),
				}),
			}
			if deps.isMain(bot) then
				table.insert(children, ui.icon("star", { key = "main", size = 12, color = "text-weak" }))
			end
			-- The pin sits beside the row, not inside it: pressing it must not also open the bot's chat. It is a toggle that
			-- shows its state: a faint outline pin while loose, a filled, strong, pressed pin while pinned.
			local pinned = (bot :: any).pinned == true
			local pinHelp = deps.t(if pinned then "fleet.unpin" else "fleet.pin")
			local pinButton = ui.iconButton({
				key = "pin",
				icon = if pinned then "pin-filled" else "pin",
				color = if pinned then "text-strong" else "text-weaker",
				pressed = pinned,
				label = pinHelp,
				help = pinHelp,
				variant = "ghost",
				size = "small",
				onPress = view:Handler(function()
					deps.updateBot(bot.id, { pinned = if pinned then nil else true })
				end),
			})
			table.insert(rows, ui.row({ key = bot.id, w = "full", gap = 2, align = "center" }, { ui.row({
				key = "open",
				grow = 1,
				minW = 0,
				h = 44,
				px = 8,
				gap = 10,
				align = "center",
				radius = 8,
				hover = "surface-2",
				role = "button",
				label = bot.name,
				onPress = view:Handler(function()
					dialog:Close()
					deps.openChat(bot)
				end),
			}, children), pinButton }))
		end
	end
	if #rows == 0 then
		table.insert(rows, ui.text(deps.t("fleet.empty"), { key = "empty", size = 12, color = "text-weak", px = 2, py = 6 }))
	end
	return ui.col({ key = "fleet", w = "full", gap = 10, pad = 14 }, {
		ui.field({ key = "query", editor = fleetEditor, w = "full", placeholder = deps.t("fleet.search") }),
		ui.col({ key = "list", w = "full", maxH = 360, minH = 0, scrollY = true, gap = 1 }, rows),
		-- The strip no longer carries a plus: creating a bot is the one rare action, and it belongs at the end of the list
		-- of bots rather than in the section's eyebrow.
		ui.row({ key = "foot", w = "full", justify = "end" }, {
			ui.button({
				key = "new",
				icon = "plus",
				text = deps.t("sidebar.add"),
				variant = "ghost",
				onPress = view:Handler(function()
					dialog:Close()
					dialog:Open("new")
				end),
			}),
		}),
	})
end

local function gallery(): UiNode
	local rows: { UiNode } = {}
	for i = 1, #Model.AVATARS, 8 do
		local items: { UiNode } = {}
		for j = i, math.min(i + 7, #Model.AVATARS) do
			local id = Model.AVATARS[j]
			table.insert(items, Sprite.node({ key = id, avatar = id, material = "solid", color = Avatar.defaultColor(id), state = "idle", age = 0, size = 36, t = 0, still = true, label = Avatar.name(id), help = Avatar.name(id) }))
		end
		table.insert(rows, ui.row({ key = "row" .. tostring(i), gap = 2 }, items))
	end
	return ui.col({ gap = 2 }, rows)
end

local function settings(view: any, _props: SettingsPageProps): UiNode?
	local prefs = deps.getPrefs()
	local list = sortedBots()
	local dialog = deps.ctx:GetService("Dialog")
	local canConfirm = type(dialog.ConfirmAsync) == "function"
	local botRows: { UiNode } = {}
	for _, bot in list do
		local status = deps.statusOf(bot)
		local faceAvatar, faceColor = avatarAndColor(bot)
		local buttons: { UiNode } = {
			Sprite.node({ key = "face", avatar = faceAvatar, material = bot.material or "solid", color = faceColor, state = "idle", age = 0, size = 30, t = 0, still = true, label = bot.name }),
		}
		-- The panel keeps its two-press remove on 1.13; here the host's own confirmation dialog is clear enough to
		-- ask once, and this row is where the user went looking for it.
		if canConfirm then
			table.insert(buttons, ui.button({
				text = deps.t("config.remove"),
				variant = "danger",
				onPress = view:Handler(function()
					local ok = dialog:ConfirmAsync({
						title = deps.t("config.remove"),
						body = deps.t("config.remove.description"),
						confirmLabel = deps.t("config.remove"),
						destructive = true,
					})
					if ok then
						deps.removeBot(bot)
					end
				end),
			}))
		end
		table.insert(botRows, ui.settingsRow({
			id = bot.id,
			title = bot.name,
			description = deps.t("settings.botLine", {
				status = deps.t("status." .. status),
				memories = #(bot.memories or {}),
				agent = bot.agentId,
			}),
		}, ui.row({ gap = 6, align = "center" }, buttons)))
	end
	if #botRows == 0 then
		table.insert(botRows, ui.settingsRow({ id = "none", title = deps.t("settings.none") }, nil))
	end
	table.insert(botRows, ui.settingsRow({ id = "new", title = deps.t("new.title"), description = deps.t("new.description") }, ui.row({ gap = 6 }, {
		ui.button({
			text = deps.t("new.create"),
			variant = "primary",
			onPress = view:Handler(function()
				deps.ctx:GetService("Dialog"):Open("new")
			end),
		}),
	})))
	local layoutOptions = {}
	for _, id in LAYOUTS do
		table.insert(layoutOptions, { value = id, label = deps.t("settings.layout." .. id) })
	end
	local sizeOptions = {}
	for _, id in { "small", "medium", "large" } do
		table.insert(sizeOptions, { value = id, label = deps.t("settings.size." .. id) })
	end
	local materialOptions = {}
	for _, id in Avatar.MATERIALS do
		table.insert(materialOptions, { value = id, label = deps.t("material." .. id) })
	end
	local savedRoot = if type(prefs.botsRoot) == "string" then prefs.botsRoot else ""
	if rootEditor == nil then
		rootEditor = deps.ctx:CreateEditor(savedRoot)
		rootEditor.Changed:Connect(function()
			deps.changed:Fire()
		end)
	elseif rootEditor:Text() == "" and savedRoot ~= "" then
		rootEditor:SetText(savedRoot)
	end
	local saveRoot = view:Handler(function()
		local path = Model.trim(rootEditor:Text())
		if deps.setBotsRoot(path) and path ~= "" then
			rootEditor:SetText(Workspace.trim(path))
		end
	end)
	local rootButtons = {
		ui.button({ text = deps.t("workspace.save"), variant = "neutral", onPress = saveRoot }),
	}
	if folderPicker() then
		table.insert(rootButtons, 1, ui.button({
			text = deps.t("workspace.browse"),
			variant = "ghost",
			onPress = view:Handler(function()
				local path = deps.pickDirectory()
				if type(path) == "string" and deps.setBotsRoot(path) then
					rootEditor:SetText(path)
				end
			end),
		}))
	end
	return ui.col({ gap = 14, pad = 16 }, {
		ui.settingsList({ title = deps.t("settings.bots") }, botRows),
		ui.settingsList({ title = deps.t("workspace.title") }, {
			ui.settingsRow({ id = "root", title = deps.t("workspace.title"), description = deps.t("workspace.description") }, ui.col({ gap = 8, w = 320 }, {
				ui.field({ key = "botsRoot", editor = rootEditor, w = "full", placeholder = deps.t("workspace.placeholder"), onSubmit = saveRoot }),
				ui.row({ gap = 6, justify = "end" }, rootButtons),
			})),
		}),
		ui.settingsList({ title = deps.t("settings.appearance") }, {
			ui.settingsRow({ id = "layout", title = deps.t("settings.layout"), description = deps.t("settings.layout.description") }, ui.select({
				key = "layout",
				value = if LAYOUT_SET[prefs.sidebarLayout or ""] then prefs.sidebarLayout else DEFAULT_LAYOUT,
				options = layoutOptions,
				onChange = view:Handler(function(event: UiEvent)
					deps.setPref("sidebarLayout", event.value or DEFAULT_LAYOUT)
				end),
			})),
			ui.settingsRow(
				{ id = "layoutPreview", title = deps.t("settings.preview"), description = deps.t("settings.preview.description", { n = PREVIEW_FLEET }) },
				layoutPreview(view, if LAYOUT_SET[prefs.sidebarLayout or ""] then prefs.sidebarLayout else DEFAULT_LAYOUT)
			),
			ui.settingsRow({ id = "size", title = deps.t("settings.size"), description = deps.t("settings.size.description") }, ui.select({
				key = "size",
				value = prefs.sidebarSize or "medium",
				options = sizeOptions,
				onChange = view:Handler(function(event: UiEvent)
					deps.setPref("sidebarSize", event.value or "medium")
				end),
			})),

			ui.settingsRow({ id = "follow", title = deps.t("settings.follow"), description = deps.t("settings.follow.description") }, ui.switch({
				key = "follow",
				checked = prefs.followPointer ~= false,
				label = deps.t("settings.follow"),
				onChange = view:Handler(function(event: UiEvent)
					deps.setPref("followPointer", event.checked == true)
				end),
			})),
			ui.settingsRow({ id = "material", title = deps.t("settings.material"), description = deps.t("settings.material.description") }, ui.select({
				key = "material",
				value = prefs.defaultMaterial or "solid",
				options = materialOptions,
				onChange = view:Handler(function(event: UiEvent)
					deps.setPref("defaultMaterial", event.value or "solid")
					draft.material = event.value or "solid"
				end),
			})),
		}),
		ui.settingsList({ title = deps.t("settings.avatars") }, {
			ui.settingsRow({ id = "gallery", title = deps.t("settings.avatars"), description = deps.t("settings.avatars.description") }, gallery()),
		}),
	})
end

function V.new(nextDeps: any)
	deps = nextDeps
	Panel.init(deps)
	draft.material = deps.getPrefs().defaultMaterial or "solid"
	return {
		sidebar = sidebar,
		newDialog = newDialog,
		fleet = fleet,
		panel = function(view: any, props: PanelProps): UiNode?
			local bot = deps.selectedBot()
			if bot == nil then
				return nil
			end
			return Panel.render(view, bot, props)
		end,
		settings = settings,
	}
end

return V
