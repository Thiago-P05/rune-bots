--!strict
-- The bot's settings panel, after Rakazo's right-hand bot panel (apps/web/src/pages/shell/bots/bot-panel.tsx:
-- profile, instructions with history, model, tools, knowledge/memory, routines) and OpenBot's agent settings
-- (name, description, avatar, instructions, runtime, access, skills, memory with "every chat", routines with history).
-- Chat itself stays in OpenCode's main session view.

local ui = require("@opencode/ui")
local Model = require("./model")
local Chat = require("./chat")
local Sprite = require("./sprite")
local Avatar = require("./avatar")
local Motion = require("./motion")
local Routines = require("./routines")
local Workspace = require("./workspace")

local P = {}

local deps: any = nil

local HEAD: any = table.freeze({ w = "full", h = 84, px = 14, gap = 12, align = "center" })
local ROOT: any = table.freeze({ grow = 1, h = "full", minH = 0 })
local MUTED: any = table.freeze({ size = 11, color = "text-weaker", truncate = true })
local NOTE: any = table.freeze({ size = 12, color = "text-weak", wrap = true })

type Editors = {
	name: any,
	description: any,
	instructions: any,
	memory: any,
	search: any,
	work: any,
	routineName: any,
	routinePrompt: any,
	routineTime: any,
	routineValue: any,
}
local editors: { [string]: Editors } = {}
type RoutineDraft = { open: boolean, id: string?, kind: string, weekday: string, paused: boolean, runIn: string }
local drafts: { [string]: RoutineDraft } = {}
local previewState: { [string]: string } = {}
local modelOptions: { { value: string, label: string } }? = nil
local skillsVersion = 0

function P.init(nextDeps: any)
	deps = nextDeps
	deps.models.Changed:Connect(function()
		modelOptions = nil
	end)
end

local function editorsFor(bot: Model.Bot): Editors
	local existing = editors[bot.id]
	if existing then
		return existing
	end
	local function make(text: string): any
		local editor = deps.ctx:CreateEditor(text)
		editor.Changed:Connect(function()
			deps.changed:Fire()
		end)
		return editor
	end
	local set: Editors = {
		name = make(bot.name),
		description = make(bot.description or ""),
		instructions = make(bot.instructions or ""),
		memory = make(""),
		search = make(""),
		work = make(""),
		routineName = make(""),
		routinePrompt = make(""),
		routineTime = make("09:00"),
		routineValue = make(""),
	}
	editors[bot.id] = set
	return set
end

local function draftFor(bot: Model.Bot): RoutineDraft
	local draft = drafts[bot.id]
	if draft == nil then
		-- New routines run as a subagent (Routines.DEFAULT_RUN_IN): a scheduled turn is noise in the bot's own chat.
		draft = { open = false, id = nil, kind = "weekdays", weekday = "1", paused = false, runIn = Routines.DEFAULT_RUN_IN }
		drafts[bot.id] = draft
	end
	return draft :: RoutineDraft
end

-- A settings row whose control is too wide for the row's end: the control goes under the title. Title and control
-- are one child of the settings list, so its hairlines fall between sections and never between a label and the
-- field, grid or chips it names. The control column adds no side padding: the list already pads its children, so
-- any here would push the fields, chips and swatches in from the title they belong to.
function P.wide(id: string, title: string, description: string?, control: UiNode?): { UiNode }
	return {
		ui.col({ key = id .. "-group", w = "full", gap = 0 }, {
			ui.settingsRow({ id = id, title = title, description = description }, nil),
			ui.col({ key = id .. "-control", pb = 16, w = "full", gap = 8 }, { control }),
		}),
	}
end

function P.flatten(groups: { { UiNode } }): { UiNode }
	local out: { UiNode } = {}
	for _, group in groups do
		for _, node in group do
			table.insert(out, node)
		end
	end
	return out
end

function P.swatches(view: any, current: string, onPick: (hex: string) -> ()): UiNode
	local items: { UiNode } = {}
	for _, hex in Avatar.PALETTE do
		table.insert(items, ui.box({
			key = hex,
			w = 22,
			h = 22,
			radius = 11,
			fill = hex,
			border = if string.lower(current or "") == hex then "border-strong" else "border-weak",
			label = hex,
			onPress = view:Handler(function()
				onPick(hex)
			end),
		}))
	end
	return ui.row({ gap = 6, wrap = true }, items)
end

function P.materialChips(view: any, current: string, onPick: (material: string) -> ()): UiNode
	local items: { UiNode } = {}
	for _, material in Avatar.MATERIALS do
		table.insert(items, ui.button({
			key = material,
			text = deps.t("material." .. material),
			variant = if material == current then "primary" else "neutral",
			onPress = view:Handler(function()
				onPick(material)
			end),
		}))
	end
	return ui.row({ gap = 4, wrap = true }, items)
end

function P.avatarGrid(view: any, current: string, material: string, color: string, onPick: (id: string) -> ()): UiNode
	return view:Memo("avatar-grid", current .. "|" .. material .. "|" .. color, function()
		local rows: { UiNode } = {}
		for i = 1, #Model.AVATARS, 6 do
			local items: { UiNode } = {}
			for j = i, math.min(i + 5, #Model.AVATARS) do
				local id = Model.AVATARS[j]
				table.insert(items, Sprite.node({
					key = id,
					avatar = id,
					material = material,
					color = if id == current then color else Avatar.defaultColor(id),
					state = "idle",
					size = 34,
					t = 0,
					age = 0,
					still = true,
					selected = id == current,
					label = Avatar.name(id),
					help = Avatar.name(id),
					onPress = view:Handler(function()
						onPick(id)
					end),
				}))
			end
			table.insert(rows, ui.row({ key = "row" .. tostring(i), gap = 2 }, items))
		end
		return ui.col({ gap = 2 }, rows)
	end)
end

-- A multiline field only takes a press on its own text: the host draws the editor at its content height inside the
-- taller frame, so the rest of the box is inert. The box around it takes the press anywhere and puts the keyboard in
-- the field, with an I-beam over the whole area. Every multiline field in the plugin goes through here.
function P.multilineField(view: any, key: string, editor: any, height: number, placeholder: string?): UiNode
	return ui.box({
		key = key .. "-hit",
		w = "full",
		cursor = "text",
		onPress = view:Handler(function()
			editor:Focus()
		end),
	}, {
		ui.field({ key = key, editor = editor, multiline = true, h = height, w = "full", placeholder = placeholder }),
	})
end

function P.modelOptions(): { { value: string, label: string } }
	if modelOptions == nil then
		local options = { { value = "", label = deps.t("config.model.default") } }
		for _, entry in deps.models:List() do
			local provider = entry.providerName or entry.providerId
			table.insert(options, { value = entry.providerId .. "/" .. entry.modelId, label = deps.t("config.model.option", { provider = provider, model = entry.name }) })
		end
		modelOptions = options
	end
	return modelOptions :: { { value: string, label: string } }
end

function P.permissionOptions(): { { value: string, label: string } }
	local options = {}
	for _, id in Model.PERMISSIONS do
		table.insert(options, { value = id, label = deps.t("perm." .. id) })
	end
	return options
end

local function options(prefix: string, ids: { string }): { { value: string, label: string } }
	local out = {}
	for _, id in ids do
		table.insert(out, { value = id, label = deps.t(prefix .. id) })
	end
	return out
end

-- A destructive action asks twice: the first press arms the button for 4 s, the second runs it. Defined before every
-- section that uses it: a local function declared further down is not in scope at render time (nil).
local armed: { [string]: number } = {}
local function confirmButton(view: any, key: string, text: string, confirm: string, variant: string, disabled: boolean, run: () -> ()): UiNode
	local ready = armed[key] ~= nil and os.clock() - armed[key] < 4
	return ui.button({
		key = key,
		text = if ready then confirm else text,
		variant = if ready then "danger" else variant,
		disabled = disabled,
		onPress = view:Handler(function()
			if armed[key] ~= nil and os.clock() - armed[key] < 4 then
				armed[key] = nil
				run()
			else
				armed[key] = os.clock()
				deps.changed:Fire()
				task.delay(4.1, function()
					deps.changed:Fire()
				end)
			end
		end),
	})
end

-- Who leads this bot in the sidebar's Teams layout: the main bot's team, or any other bot's. The main bot leads and
-- has no row. Only the sidebar reads it, so it is a plain record field with no file rewrite.
-- Pinned bots stay at full size in every sidebar layout. A plain record field, like the team.
local function pinRow(view: any, bot: Model.Bot): UiNode
	return ui.settingsRow({ id = "pin", title = deps.t("config.pin"), description = deps.t("config.pin.description") }, ui.switch({
		key = "pin",
		checked = (bot :: any).pinned == true,
		label = deps.t("config.pin"),
		onChange = view:Handler(function(event: UiEvent)
			deps.updateBot(bot.id, { pinned = if event.checked == true then true else nil })
		end),
	}))
end

local function teamRows(view: any, bot: Model.Bot): { UiNode }
	if deps.isMain(bot) then
		return { pinRow(view, bot) }
	end
	local options = { { value = "", label = deps.t("config.team.main") } }
	local known: { [string]: boolean } = {}
	for _, other in deps.getBots() do
		if other.id ~= bot.id and not deps.isMain(other) then
			table.insert(options, { value = other.id, label = other.name or other.id })
			known[other.id] = true
		end
	end
	local leader = (bot :: any).leader
	local current = if type(leader) == "string" and known[leader] then leader else ""
	return {
		pinRow(view, bot),
		ui.settingsRow({ id = "team", title = deps.t("config.team"), description = deps.t("config.team.description") }, ui.select({
			key = "team",
			value = current,
			options = options,
			onChange = view:Handler(function(event: UiEvent)
				deps.updateBot(bot.id, { leader = if event.value and event.value ~= "" then event.value else nil })
			end),
		})),
	}
end

local function chatButton(view: any, bot: Model.Bot): UiNode
	return ui.button({
		text = deps.t(if bot.sessionId then "config.openChat" else "chat.start"),
		variant = "primary",
		-- openChat makes the chat when the bot has none: the same press both starts and opens it.
		onPress = view:Handler(function()
			deps.openChat(bot)
		end),
	})
end

local function header(view: any, bot: Model.Bot): UiNode
	local live, age, blend = deps.animation(bot)
	local forced = previewState[bot.id]
	local state = if forced ~= nil and forced ~= "" then forced else live
	return ui.row(HEAD, {
		Sprite.node({
			key = "preview",
			avatar = bot.avatarId,
			material = bot.material or "solid",
			color = bot.color,
			state = state,
			age = age,
			blend = if state == live then blend else nil,
			size = 64,
			t = os.clock(),
			pad = 4,
			label = bot.name,
		}),
		ui.col({ grow = 1, minW = 0, gap = 2 }, {
			ui.text(bot.name, { size = 16, weight = "semibold", color = "text-strong", truncate = true }),
			ui.text(if bot.description and bot.description ~= "" and bot.description ~= bot.name then bot.description else deps.t("status." .. live), MUTED),
		}),
		chatButton(view, bot),
	})
end

local function profile(view: any, bot: Model.Bot, ed: Editors): UiNode
	local material = bot.material or "solid"
	local forced = previewState[bot.id]
	local previewOptions = { { value = "", label = deps.t("state.live") } }
	for _, state in Motion.STATES do
		table.insert(previewOptions, { value = state, label = deps.t("status." .. state) })
	end
	local saveName = view:Handler(function()
		local name = Model.trim(ed.name:Text())
		local description = Model.oneLine(ed.description:Text())
		if name ~= "" then
			deps.saveBot(bot.id, { name = name, description = description })
		end
	end)
	return ui.settingsList({ title = deps.t("config.identity") }, P.flatten({
		P.wide("name", deps.t("config.name"), deps.t("config.name.description"), ui.col({ gap = 8, w = "full" }, {
			ui.field({ key = "name", editor = ed.name, w = "full", placeholder = deps.t("config.name"), onSubmit = saveName }),
			ui.field({ key = "description", editor = ed.description, w = "full", placeholder = deps.t("config.description"), onSubmit = saveName }),
			ui.row({ justify = "end", w = "full" }, { ui.button({ text = deps.t("config.save"), variant = "neutral", onPress = saveName }) }),
		})),
		P.wide("avatar", deps.t("config.avatar"), deps.t("config.avatar.description"),
			P.avatarGrid(view, bot.avatarId, material, bot.color, function(id: string)
				deps.updateBot(bot.id, { avatarId = id, color = Avatar.defaultColor(id) })
			end)),
		P.wide("material", deps.t("config.material"), deps.t("config.material.description"),
			P.materialChips(view, material, function(next: string)
				deps.updateBot(bot.id, { material = next })
			end)),
		P.wide("color", deps.t("config.color"), nil,
			P.swatches(view, bot.color, function(hex: string)
				deps.saveBot(bot.id, { color = hex }, true)
			end)),
		{
			ui.settingsRow({ id = "preview", title = deps.t("config.preview"), description = deps.t("config.preview.description") }, ui.select({
				key = "preview",
				value = forced or "",
				options = previewOptions,
				onChange = view:Handler(function(event: UiEvent)
					previewState[bot.id] = event.value or ""
					deps.changed:Fire()
				end),
			})),
		},
	}))
end

local function behavior(view: any, bot: Model.Bot, ed: Editors): UiNode
	local history: { UiNode } = {}
	for index, revision in bot.history or {} do
		if index <= 5 then
			table.insert(history, ui.row({ key = "rev" .. tostring(index), w = "full", gap = 8, align = "center" }, {
				ui.col({ grow = 1, minW = 0, gap = 0 }, {
					ui.text(Model.preview(revision.text, 70), { size = 12, color = "text-base", truncate = true }),
					ui.text(deps.i18n:Date(revision.at, "monthDayTime"), MUTED),
				}),
				ui.button({
					text = deps.t("config.restore"),
					variant = "ghost",
					onPress = view:Handler(function()
						ed.instructions:SetText(revision.text)
					end),
				}),
			}))
		end
	end
	local rows = P.flatten({
		P.wide("instructions", deps.t("config.instructions"), deps.t("config.instructions.editable"), ui.col({ gap = 8, w = "full" }, {
			P.multilineField(view, "instructions", ed.instructions, 160, deps.t("config.instructions.placeholder")),
			ui.row({ w = "full", justify = "end", gap = 6 }, {
				ui.button({
					text = deps.t("config.apply"),
					variant = "primary",
					disabled = Model.trim(ed.instructions:Text()) == Model.trim(bot.instructions or ""),
					onPress = view:Handler(function()
						deps.saveBot(bot.id, { instructions = Model.trim(ed.instructions:Text()) })
					end),
				}),
			}),
		})),
		if #history > 0 then P.wide("history", deps.t("config.history"), deps.t("config.history.description"), ui.col({ gap = 6, w = "full" }, history)) else {},
		teamRows(view, bot),
		{
			ui.settingsRow({ id = "base", title = deps.t("config.base"), description = deps.t("config.base.description") }, ui.select({
				key = "base",
				value = bot.base or "build",
				options = {
					{ value = "build", label = deps.t("config.base.build") },
					{ value = "plan", label = deps.t("config.base.plan") },
				},
				onChange = view:Handler(function(event: UiEvent)
					local base = event.value or "build"
					local patch: { [string]: any } = { base = base }
					if base == "plan" then
						patch.permission = "readonly"
					elseif bot.permission == "readonly" then
						patch.permission = "ask"
					end
					deps.saveBot(bot.id, patch)
				end),
			})),
			ui.settingsRow({ id = "model", title = deps.t("config.model"), description = deps.t("config.model.description") }, ui.select({
				key = "model",
				value = bot.model or "",
				options = P.modelOptions(),
				onChange = view:Handler(function(event: UiEvent)
					deps.saveBot(bot.id, { model = event.value or "" })
				end),
			})),
			ui.settingsRow({ id = "permissions", title = deps.t("config.permissions"), description = deps.t("config.permissions.description") }, ui.select({
				key = "permission",
				value = bot.permission or "ask",
				options = P.permissionOptions(),
				onChange = view:Handler(function(event: UiEvent)
					deps.saveBot(bot.id, { permission = event.value or "ask" })
				end),
			})),
		},
	})
	return ui.settingsList({ title = deps.t("config.behavior") }, rows)
end

local function skillsSection(view: any, bot: Model.Bot): UiNode
	local mode = bot.skillsMode or "all"
	local rows: { UiNode } = {
		ui.settingsRow({ id = "skillsMode", title = deps.t("skills.mode"), description = deps.t("skills.mode.description") }, ui.select({
			key = "skillsMode",
			value = mode,
			options = options("skills.mode.", { "all", "selected" }),
			onChange = view:Handler(function(event: UiEvent)
				deps.saveBot(bot.id, { skillsMode = event.value or "all" })
			end),
		})),
	}
	if mode == "selected" then
		local chosen: { [string]: boolean } = {}
		for _, id in bot.skills or {} do
			chosen[id] = true
		end
		local list, err = Chat.skills(deps, skillsVersion)
		local items: { UiNode } = {}
		for _, skill in list do
			if type(skill) == "table" and type(skill.id) == "string" then
				local id = skill.id
				table.insert(items, ui.checkbox({
					key = id,
					text = tostring(skill.name or id),
					description = Model.preview(skill.description, 110),
					checked = chosen[id] == true,
					onChange = view:Handler(function(event: UiEvent)
						local next: { string } = {}
						for _, existing in bot.skills or {} do
							if existing ~= id then
								table.insert(next, existing)
							end
						end
						if event.checked then
							table.insert(next, id)
						end
						deps.saveBot(bot.id, { skills = next }, true)
					end),
				}))
			end
		end
		if #items == 0 then
			table.insert(items, ui.text(err or deps.t("skills.none"), NOTE))
		end
		for _, node in P.wide("skillList", deps.t("skills.list"), deps.t("skills.list.description"), ui.col({ gap = 8, w = "full" }, items)) do
			table.insert(rows, node)
		end
	end
	return ui.settingsList({ title = deps.t("skills.title") }, rows)
end

local function memorySection(view: any, bot: Model.Bot, ed: Editors): UiNode
	local query = string.lower(Model.trim(ed.search:Text()))
	local items: { UiNode } = {}
	local memories = bot.memories or {}
	for index = #memories, 1, -1 do
		local memory = memories[index]
		local haystack = string.lower(memory.text .. " " .. (memory.topic or ""))
		if query == "" or string.find(haystack, query, 1, true) then
			local originKey = if type(memory.origin) == "string" then memory.origin else "automatic"
			local origin = deps.t("memory.origin." .. originKey)
			if originKey == "bot" and memory.by then
				origin = origin .. " (" .. memory.by .. ")"
			end
			local title = if memory.topic and memory.topic ~= "" then memory.topic .. ": " .. memory.text else memory.text
			local detail = if type(memory.at) == "number" then origin .. " | " .. deps.i18n:Date(memory.at, "monthDay") else origin
			table.insert(items, ui.row({ key = memory.id, w = "full", gap = 8, align = "center", py = 2 }, {
				ui.col({ grow = 1, minW = 0, gap = 2 }, {
					ui.text(title, { size = 12, color = "text-base", wrap = true }),
					ui.text(detail, MUTED),
				}),
				ui.switch({
					key = "essential",
					checked = memory.essential,
					label = deps.t("memory.essential"),
					help = deps.t("memory.essential.help"),
					onChange = view:Handler(function(event: UiEvent)
						deps.editMemory(bot.id, memory.id, { essential = event.checked == true })
					end),
				}),
				ui.iconButton({
					key = "delete",
					icon = "trash",
					variant = "ghost",
					label = deps.t("memory.delete"),
					help = deps.t("memory.delete"),
					onPress = view:Handler(function()
						deps.editMemory(bot.id, memory.id, nil)
					end),
				}),
			}))
		end
	end
	if #items == 0 then
		table.insert(items, ui.text(if #memories == 0 then deps.t("memory.empty") else deps.t("memory.noMatch"), NOTE))
	end
	local add = view:Handler(function()
		local text = Model.trim(ed.memory:Text())
		if text ~= "" then
			local _, reason = deps.addMemory(bot.id, text, "manual")
			if reason == "secret" then
				deps.toast:Show({ title = deps.t("toast.error"), description = deps.t("memory.secret"), variant = "error" })
			else
				ed.memory:SetText("")
			end
		end
	end)
	return ui.settingsList({ title = deps.t("memory.title") }, P.flatten({
		P.wide("memoryAdd", deps.t("memory.add"), deps.t("memory.add.description"), ui.row({ gap = 8, w = "full", align = "center" }, {
			ui.field({ key = "memory", editor = ed.memory, grow = 1, placeholder = deps.t("memory.placeholder"), onSubmit = add }),
			ui.button({ text = deps.t("memory.addButton"), variant = "neutral", onPress = add }),
		})),
		P.wide("memoryList", deps.t("memory.list", { count = #memories }), deps.t("memory.list.description"), ui.col({ gap = 6, w = "full" }, {
			ui.field({ key = "search", editor = ed.search, variant = "filter", icon = "magnifying-glass", w = "full", placeholder = deps.t("memory.search"), clearable = true }),
			ui.col({ gap = 4, w = "full" }, items),
		})),
		{
			ui.settingsRow({ id = "memoryFile", title = deps.t("memory.file"), description = deps.memoryPath(bot) },
				confirmButton(view, "clear-" .. bot.id, deps.t("memory.clear"), deps.t("confirm.clear"), "ghost", #memories == 0, function()
					deps.saveBot(bot.id, { memories = {}, archive = {} })
				end)),
		},
	}))
end

-- Open work: what the bot is carrying from one conversation to the next of the same chat. newConversation writes it
-- into the record as the handoff brief; this list is where the user keeps it honest.
local function openWorkSection(view: any, bot: Model.Bot, ed: Editors): UiNode
	local items: { Model.WorkItem } = bot.openWork or {}
	local function save(next: { Model.WorkItem })
		deps.updateBot(bot.id, { openWork = next })
	end
	local rows: { UiNode } = {}
	local full = #items >= Model.OPEN_WORK_LIMIT
	local add = view:Handler(function()
		local text = Model.trim(ed.work:Text())
		-- Model.OPEN_WORK_LIMIT items: the list also bounds the prompt, so it is a shortlist, not a backlog.
		if text == "" or #items >= Model.OPEN_WORK_LIMIT then
			return
		end
		ed.work:SetText("")
		local next = table.clone(items)
		table.insert(next, { id = Model.newId("work-"), text = text, done = false, at = Model.now() })
		save(next)
	end)
	for _, node in P.wide("openWorkAdd", deps.t("config.openWork.add"), nil, ui.row({ gap = 8, w = "full", align = "center" }, {
		ui.field({ key = "work", editor = ed.work, grow = 1, placeholder = deps.t("config.openWork.add"), onSubmit = add }),
		ui.button({ text = deps.t("config.openWork.add"), variant = "neutral", disabled = full, onPress = add }),
	})) do
		table.insert(rows, node)
	end
	for _, item in items do
		local id = item.id
		local added = if item.at ~= nil then deps.i18n:Date(item.at, "monthDay") else nil
		table.insert(rows, ui.row({ key = id, w = "full", gap = 8, align = "center", py = 8 }, {
			ui.checkbox({
				key = "done",
				text = item.text,
				description = added,
				checked = item.done == true,
				grow = 1,
				label = deps.t("config.openWork.done"),
				onChange = view:Handler(function(event: UiEvent)
					local next: { Model.WorkItem } = {}
					for _, existing in items do
						if existing.id == id then
							local copy: Model.WorkItem = table.clone(existing)
							copy.done = event.checked == true
							table.insert(next, copy)
						else
							table.insert(next, existing)
						end
					end
					save(next)
				end),
			}),
			ui.iconButton({
				key = "delete",
				icon = "trash",
				variant = "ghost",
				label = deps.t("config.openWork.delete"),
				help = deps.t("config.openWork.delete"),
				onPress = view:Handler(function()
					local next: { Model.WorkItem } = {}
					for _, existing in items do
						if existing.id ~= id then
							table.insert(next, existing)
						end
					end
					save(next)
				end),
			}),
		}))
	end
	if #items == 0 then
		table.insert(rows, ui.row({ key = "empty", w = "full", py = 8 }, { ui.text(deps.t("config.openWork.empty"), NOTE) }))
	end
	return ui.settingsList({ title = deps.t("config.openWork") }, rows)
end

local function automationBelongs(automation: any, bot: Model.Bot): boolean
	if type(automation) ~= "table" or bot.sessionId == nil then
		return false
	end
	if automation.sessionID == bot.sessionId then
		return true
	end
	local action = automation.action
	return type(action) == "table" and type(action.to) == "table" and action.to.session == bot.sessionId
end

local function scheduleLabel(schedule: Routines.Schedule): string
	local kind = schedule.kind
	if kind == "weekly" then
		return deps.t("routines.label.weekly", { day = deps.t("weekday." .. (schedule.weekday or "1")), time = schedule.time or "" })
	elseif kind == "daily" or kind == "weekdays" then
		return deps.t("routines.label." .. kind, { time = schedule.time or "" })
	elseif kind == "hours" then
		return deps.t("routines.label.hours", { count = tonumber(schedule.value or "") or 1 })
	elseif kind == "once" then
		return deps.t("routines.label.once", { at = string.gsub(schedule.value or "", "T", " ") })
	end
	return deps.t("routines.label.cron", { cron = schedule.value or "" })
end

-- A routine's prompt carries a "[Routine: name]" marker so the turns it triggers are not mistaken for user
-- interactions. The editor never shows the marker, and saving reuses the one already stored instead of stacking it.
local function routinePrompt(name: string, prompt: string, mark: boolean): string
	if mark then
		if string.find(prompt, "^%[Routine") then
			return prompt
		end
		return "[Routine: " .. name .. "] " .. prompt
	end
	return (string.gsub(prompt, "^%[Routine:[^%]]*%]%s*", "", 1))
end

local function openDraft(bot: Model.Bot, ed: Editors, automation: any?)
	local draft = draftFor(bot)
	draft.open = true
	if automation == nil then
		draft.id = nil
		draft.paused = false
		draft.kind = "weekdays"
		draft.weekday = "1"
		draft.runIn = Routines.DEFAULT_RUN_IN
		ed.routineName:SetText("")
		ed.routinePrompt:SetText("")
		ed.routineTime:SetText("09:00")
		ed.routineValue:SetText("")
	else
		local schedule = Routines.fromTrigger(automation.trigger)
		draft.id = automation.id
		draft.paused = automation.status == "paused"
		draft.kind = schedule.kind
		draft.weekday = schedule.weekday or "1"
		-- routineMeta is where the choice is kept (a host may answer an automation without its action); a routine made
		-- before the choice existed falls back to how its action addresses the run.
		local meta: { [string]: Model.RoutineMeta } = bot.routineMeta or {}
		local stored = meta[automation.id]
		local action = automation.action
		local to = if type(action) == "table" then action.to else nil
		local fromAction = if type(to) == "table" and type(to.subagent) == "string" then "subagent" else "chat"
		draft.runIn = if stored ~= nil and stored.runIn ~= nil then Routines.runInOf(stored.runIn) else fromAction
		ed.routineName:SetText(tostring(automation.name or ""))
		ed.routinePrompt:SetText(routinePrompt(tostring(automation.name or ""), if type(automation.action) == "table" then tostring(automation.action.prompt or "") else "", false))
		ed.routineTime:SetText(schedule.time or "09:00")
		ed.routineValue:SetText(schedule.value or "")
	end
	deps.changed:Fire()
end

-- A routine that runs in a subagent addresses the bot's own agent from a child session, so the host accepts it only
-- if that agent may be started as one (`mode: all`). The agent file is the plugin's to write and one written before
-- this existed still says `primary`, so a subagent routine rewrites it first. An adopted agent keeps its own file.
local function writeAgentForSubagent(bot: Model.Bot): boolean
	if bot.owned ~= true then
		return true
	end
	local err = deps.writeAgent(bot)
	if err ~= nil then
		deps.toast:Show({ title = deps.t("toast.error"), description = err, variant = "error" })
		return false
	end
	deps.refreshAgents()
	return true
end

local function routineEditor(view: any, bot: Model.Bot, ed: Editors, directory: string?): { UiNode }
	local draft = draftFor(bot)
	local kind = draft.kind
	local scheduleControls: { UiNode } = {
		ui.select({
			key = "kind",
			value = kind,
			options = options("routines.kind.", Routines.KINDS),
			onChange = view:Handler(function(event: UiEvent)
				draft.kind = event.value or "daily"
				deps.changed:Fire()
			end),
		}),
	}
	if kind == "weekly" then
		table.insert(scheduleControls, ui.select({
			key = "weekday",
			value = draft.weekday,
			options = options("weekday.", Routines.WEEKDAYS),
			onChange = view:Handler(function(event: UiEvent)
				draft.weekday = event.value or "1"
				deps.changed:Fire()
			end),
		}))
	end
	if kind == "daily" or kind == "weekdays" or kind == "weekly" then
		table.insert(scheduleControls, ui.field({ key = "time", editor = ed.routineTime, w = 80, placeholder = "09:00" }))
	else
		table.insert(scheduleControls, ui.field({
			key = "value",
			editor = ed.routineValue,
			grow = 1,
			placeholder = deps.t("routines.value." .. kind),
		}))
	end
	local save = view:Handler(function()
		local name = Model.trim(ed.routineName:Text())
		local prompt = Model.trim(ed.routinePrompt:Text())
		if name == "" or prompt == "" then
			deps.toast:Show({ title = deps.t("toast.error"), description = deps.t("routines.invalid"), variant = "error" })
			return
		end
		local schedule: Routines.Schedule = { kind = kind, time = ed.routineTime:Text(), weekday = draft.weekday, value = ed.routineValue:Text() }
		local trigger, reason = Routines.trigger(schedule)
		if trigger == nil then
			deps.toast:Show({ title = deps.t("toast.error"), description = deps.t("routines.bad." .. tostring(reason)), variant = "error" })
			return
		end
		-- The file has to be on disk before the host is asked: it refuses a subagent target whose agent is primary-only.
		if draft.runIn == "subagent" and not writeAgentForSubagent(bot) then
			return
		end
		-- OpenCode automations have no update: an edit replaces the routine. Create the replacement first so a
		-- failed create never destroys the original; only then remove the old one, undoing the new one if that fails.
		local oldId = draft.id
		local err, id = Chat.createAutomation(deps, name, routinePrompt(name, prompt, true), trigger, bot.sessionId :: string, draft.runIn, bot.agentId, directory)
		if err then
			deps.toast:Show({ title = deps.t("toast.error"), description = err, variant = "error" })
			return
		end
		if type(id) == "string" and oldId ~= nil then
			local deleteErr = Chat.deleteAutomation(deps, oldId)
			if deleteErr then
				Chat.deleteAutomation(deps, id)
				deps.toast:Show({ title = deps.t("toast.error"), description = deleteErr, variant = "error" })
				return
			end
		end
		if type(id) == "string" and draft.paused then
			Chat.automationAction(deps, "pause", id)
		end
		if type(id) == "string" then
			local meta = table.clone(bot.routineMeta or {})
			if oldId ~= nil then
				meta[oldId] = nil
			end
			-- The schedule and where it runs are read back by the editor and by the routine list; the record carries
			-- them because a host may answer an automation without its action.
			local entry: Model.RoutineMeta = { kind = kind, time = schedule.time, weekday = schedule.weekday, value = schedule.value, runIn = draft.runIn }
			meta[id] = entry
			deps.updateBot(bot.id, { routineMeta = meta })
			draft.id = id
		end
		draft.open = false
		deps.toast:Show({ title = deps.t("routines.saved"), variant = "success" })
		deps.changed:Fire()
	end)
	return P.wide("routineEditor", deps.t(if draft.id then "routines.edit" else "routines.new"), deps.t("routines.new.description"), ui.col({ gap = 8, w = "full" }, {
		ui.field({ key = "rname", editor = ed.routineName, w = "full", placeholder = deps.t("routines.name") }),
		P.multilineField(view, "rprompt", ed.routinePrompt, 90, deps.t("routines.prompt")),
		ui.row({ gap = 8, w = "full", align = "center", wrap = true }, scheduleControls),
		ui.row({ gap = 8, w = "full", align = "center" }, {
			ui.text(deps.t("routines.runIn"), { size = 12, color = "text-weak" }),
			ui.select({
				key = "runIn",
				value = draft.runIn,
				options = options("routines.runIn.", Routines.RUN_IN),
				onChange = view:Handler(function(event: UiEvent)
					draft.runIn = Routines.runInOf(event.value)
					deps.changed:Fire()
				end),
			}),
		}),
		ui.text(deps.t("routines.runIn.help"), NOTE),
		ui.row({ gap = 6, w = "full", justify = "end" }, {
			ui.button({
				text = deps.t("routines.cancel"),
				variant = "ghost",
				onPress = view:Handler(function()
					draft.open = false
					deps.changed:Fire()
				end),
			}),
			ui.button({ text = deps.t("routines.save"), variant = "primary", onPress = save }),
		}),
	}))
end

local function routinesSection(view: any, bot: Model.Bot, props: PanelProps, ed: Editors): UiNode
	if bot.sessionId == nil then
		return ui.settingsList({ title = deps.t("config.routines") }, {
			ui.settingsRow({ id = "noSession", title = deps.t("routines.noSession") }, nil),
		})
	end
	local session = deps.sessions:Get(bot.sessionId)
	local directory = if session ~= nil then session.directory else props.directory
	local automations, err = Chat.automations(deps, directory, deps.changed:Version())
	local rows: { UiNode } = {}
	for _, automation in automations do
		if automationBelongs(automation, bot) then
			local meta = (bot.routineMeta or {})[automation.id]
			local schedule = if meta then meta :: any else Routines.fromTrigger(automation.trigger)
			local active = automation.status ~= "paused" and automation.status ~= "done"
			local details: { string } = { scheduleLabel(schedule) }
			if active and type(automation.nextDueAt) == "number" then
				table.insert(details, deps.t("routines.next", { at = deps.i18n:Date(automation.nextDueAt, "monthDayTime") }))
			end
			local runs = tonumber(automation.runCount) or 0
			if runs > 0 then
				local last = if type(automation.lastRunAt) == "number" then deps.i18n:Date(automation.lastRunAt, "monthDayTime") else ""
				table.insert(details, deps.t("routines.history", { count = runs, last = last, outcome = deps.t("outcome." .. tostring(automation.lastOutcome or "fired")) }))
			else
				table.insert(details, deps.t("routines.neverRan"))
			end
			local prompt = if type(automation.action) == "table" then tostring(automation.action.prompt or "") else ""
			-- The routine's header, its buttons and its last output are one child of the settings list, so
			-- its hairlines fall between routines and never between a routine and its own name or buttons.
			local output = type(automation.lastOutput) == "string" and automation.lastOutput ~= ""
			local group: { UiNode } = {
				ui.settingsRow({
					id = automation.id,
					title = tostring(automation.name or automation.id),
					description = table.concat(details, deps.t("routines.separator")),
				}, ui.switch({
					key = "active",
					checked = active,
					label = deps.t("routines.active"),
					help = deps.t("routines.active"),
					onChange = view:Handler(function(event: UiEvent)
						local actionErr = Chat.automationAction(deps, if event.checked then "resume" else "pause", automation.id)
						if actionErr then
							deps.toast:Show({ title = deps.t("toast.error"), description = actionErr, variant = "error" })
						end
						deps.changed:Fire()
					end),
				})),
				ui.row({ key = automation.id .. "-actions", pb = if output then 8 else 16, gap = 6, w = "full", wrap = true, align = "center" }, {
					ui.button({
						text = deps.t("routines.runNow"),
						variant = "neutral",
						onPress = view:Handler(function()
							deps.runRoutine(bot, tostring(automation.name or ""), routinePrompt(tostring(automation.name or ""), prompt, true))
						end),
					}),
					ui.button({
						text = deps.t("routines.editButton"),
						variant = "ghost",
						onPress = view:Handler(function()
							openDraft(bot, ed, automation)
						end),
					}),
					confirmButton(view, "delete-" .. automation.id, deps.t("routines.delete"), deps.t("confirm.remove"), "ghost", false, function()
						local deleteErr = Chat.deleteAutomation(deps, automation.id)
						if deleteErr then
							deps.toast:Show({ title = deps.t("toast.error"), description = deleteErr, variant = "error" })
						end
						deps.changed:Fire()
					end),
				}),
			}
			if output then
				table.insert(group, ui.text(Model.preview(automation.lastOutput, 160), { key = automation.id .. "-out", size = 11, color = "text-weaker", wrap = true, pb = 12 }))
			end
			table.insert(rows, ui.col({ key = automation.id .. "-group", w = "full", gap = 0 }, group))
		end
	end
	if #rows == 0 then
		local message = err or deps.t("routines.empty")
		if type(err) == "string" then
			local lower = string.lower(err)
			if string.find(lower, "disabled") or string.find(lower, "403") or string.find(lower, "404") then
				message = deps.t("routines.disabled")
			end
		end
		table.insert(rows, ui.settingsRow({ id = "empty", title = message, description = deps.t("routines.about") }, nil))
	end
	local draft = draftFor(bot)
	if draft.open then
		for _, node in routineEditor(view, bot, ed, directory) do
			table.insert(rows, node)
		end
	else
		table.insert(rows, ui.row({ key = "add", py = 12, w = "full" }, {
			ui.button({
				text = deps.t("routines.add"),
				icon = "plus",
				variant = "neutral",
				onPress = view:Handler(function()
					openDraft(bot, ed, nil)
				end),
			}),
		}))
	end
	return ui.settingsList({ title = deps.t("config.routines") }, rows)
end

local function teamSection(view: any, bot: Model.Bot): { UiNode }
	local main = deps.isMain(bot)
	local talks = bot.canTalk ~= false
	local settings = ui.settingsList({ title = deps.t("team.title") }, {
		ui.settingsRow({ id = "main", title = deps.t("team.main"), description = deps.t("team.main.description") }, ui.switch({
			key = "main",
			checked = main,
			label = deps.t("team.main"),
			disabled = bot.owned ~= true,
			onChange = view:Handler(function(event: UiEvent)
				deps.setMain(if event.checked then bot.id else nil)
			end),
		})),
		ui.settingsRow({ id = "talk", title = deps.t("team.talk"), description = deps.t("team.talk.description") }, ui.switch({
			key = "talk",
			checked = talks,
			label = deps.t("team.talk"),
			onChange = view:Handler(function(event: UiEvent)
				deps.saveBot(bot.id, { canTalk = event.checked == true }, true)
			end),
		})),
	})
	local rows: { UiNode } = {}
	local bots = deps.getBots()
	local function nameOf(id: string?): string
		if id == nil then
			return deps.t("team.someone")
		end
		local other = bots[id]
		return if other then other.name else id
	end
	for index, entry in deps.activity() do
		if (entry.from == bot.id or entry.to == bot.id) and #rows < 15 then
			table.insert(rows, ui.settingsRow({
				id = "act" .. tostring(index),
				title = deps.t("team.event." .. entry.kind, { from = nameOf(entry.from), to = nameOf(entry.to) }),
				description = deps.i18n:Date(entry.at, "monthDayTime") .. deps.t("routines.separator") .. entry.text,
			}, nil))
		end
	end
	if #rows == 0 then
		table.insert(rows, ui.settingsRow({ id = "none", title = deps.t("team.empty"), description = deps.t("team.empty.description") }, nil))
	end
	return { settings, ui.settingsList({ title = deps.t("team.activity") }, rows) }
end

local function conversation(view: any, bot: Model.Bot): UiNode
	-- Read once, in render, so the row and the host's own session stay in step (Sessions:Get registers the dependency).
	local session = if bot.sessionId ~= nil then deps.sessions:Get(bot.sessionId) else nil
	local used, limit = Chat.contextOf(deps, session)
	-- The same line init.luau's background check compacts at, so the number explains when it will act on its own.
	local contextLine = if used > 0 and limit > 0
		then deps.t("config.context.value", {
			percent = string.format("%d", math.floor(used / limit * 100)),
			used = string.format("%d", used),
			limit = string.format("%d", limit),
		})
		else deps.t("config.context.unknown")
	local rows: { UiNode } = {
		ui.settingsRow({ id = "agent", title = deps.t("config.agent", { id = bot.agentId }), description = if bot.owned == true then deps.t("config.owned") else deps.t("config.adopted") }, nil),
		ui.settingsRow({ id = "session", title = deps.t("config.session", { id = bot.sessionId or "—" }), description = deps.t("config.newConversation.description") }, ui.button({
			text = deps.t("config.newConversation"),
			variant = "neutral",
			onPress = view:Handler(function()
				deps.newConversation(bot)
			end),
		})),
		ui.settingsRow({ id = "compact", title = deps.t("config.compact"), description = deps.t("config.compact.description") }, ui.button({
			key = "compact",
			text = deps.t("config.compact"),
			variant = "neutral",
			disabled = session == nil,
			onPress = view:Handler(function()
				local id = bot.sessionId
				if id == nil then
					return
				end
				local err = Chat.compact(deps, id)
				if err ~= nil then
					deps.toast:Show({ title = deps.t("toast.error"), description = err, variant = "error" })
				else
					deps.toast:Show({ title = deps.t("config.compact.done"), variant = "success" })
				end
			end),
		})),
		ui.settingsRow({ id = "context", title = deps.t("config.context"), description = contextLine }, nil),
	}
	local folder = bot.directory
	if type(folder) == "string" and folder ~= "" then
		table.insert(rows, ui.settingsRow({ id = "folder", title = deps.t("workspace.path"), description = folder }, ui.button({
			text = deps.t("workspace.reveal"),
			variant = "ghost",
			onPress = view:Handler(function()
				deps.system:Reveal(folder :: string)
			end),
		})))
	end
	local sessionDir = if session ~= nil then session.directory else ""
	local placed = type(folder) == "string" and folder ~= "" and Workspace.same(sessionDir, folder)
	if bot.sessionId ~= nil and not placed then
		table.insert(rows, ui.settingsRow({ id = "move", title = deps.t("workspace.move"), description = deps.t("workspace.move.description") }, ui.button({
			text = deps.t("workspace.move"),
			variant = "neutral",
			onPress = view:Handler(function()
				deps.moveChat(bot)
			end),
		})))
	end
	-- A removal is irreversible and deletes the agent file too: on 1.14+ the host's confirmation dialog says so
	-- once; 1.13 keeps the two-press button. The two-press window is short, so the dialog is the clearer path.
	local removeControl: UiNode
	local dialog = deps.ctx:GetService("Dialog")
	if type(dialog.ConfirmAsync) == "function" then
		removeControl = ui.button({
			key = "remove-" .. bot.id,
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
		})
	else
		removeControl = confirmButton(view, "remove-" .. bot.id, deps.t("config.remove"), deps.t("confirm.remove"), "danger", false, function()
			deps.removeBot(bot)
		end)
	end
	table.insert(rows, ui.settingsRow({ id = "remove", title = deps.t("config.remove"), description = deps.t("config.remove.description") }, removeControl))
	return ui.settingsList({ title = deps.t("config.session.title") }, rows)
end

local function legacyNotice(view: any, bot: Model.Bot): UiNode
	return ui.settingsList({ title = deps.t("legacy.title") }, {
		ui.settingsRow({ id = "legacy", title = deps.t("legacy.body", { agent = bot.agentId }), description = deps.t("legacy.description") }, ui.button({
			text = deps.t("legacy.action"),
			variant = "primary",
			onPress = view:Handler(function()
				deps.makeEditable(bot)
			end),
		})),
	})
end

-- The panel's pages, as Rakazo's bot panel views (settings, routines) and OpenBot's agent settings tabs.
local TABS = { "profile", "behavior", "memory", "routines", "team", "chat" }
local currentTab = "profile"

function P.render(view: any, bot: Model.Bot, props: PanelProps): UiNode
	deps.animVersion()
	local ed = editorsFor(bot)
	local tabs: { UiNode } = {}
	for _, id in TABS do
		table.insert(tabs, ui.button({
			key = id,
			text = deps.t("tab." .. id),
			variant = if currentTab == id then "primary" else "ghost",
			size = "small",
			onPress = view:Handler(function()
				currentTab = id
				deps.changed:Fire()
			end),
		}))
	end
	local sections: { UiNode } = {}
	if bot.owned ~= true then
		table.insert(sections, legacyNotice(view, bot))
	end
	if currentTab == "profile" then
		table.insert(sections, profile(view, bot, ed))
	elseif currentTab == "behavior" then
		if bot.owned == true then
			table.insert(sections, behavior(view, bot, ed))
			table.insert(sections, skillsSection(view, bot))
		end
	elseif currentTab == "memory" then
		table.insert(sections, memorySection(view, bot, ed))
	elseif currentTab == "routines" then
		table.insert(sections, routinesSection(view, bot, props, ed))
	elseif currentTab == "team" then
		for _, node in teamSection(view, bot) do
			table.insert(sections, node)
		end
	else
		table.insert(sections, conversation(view, bot))
		table.insert(sections, openWorkSection(view, bot, ed))
	end
	return ui.col(ROOT, {
		header(view, bot),
		ui.row({ w = "full", px = 12, pb = 8, gap = 4, wrap = true }, tabs),
		ui.divider(),
		ui.col({ grow = 1, scrollY = true, px = 16, py = 14, gap = 14 }, sections),
	})
end

return P
