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

local function sortedBots(): { Model.Bot }
	local list: { Model.Bot } = {}
	for _, bot in deps.getBots() do
		table.insert(list, bot)
	end
	table.sort(list, function(a: Model.Bot, b: Model.Bot): boolean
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
local function botTile(view: any, bot: Model.Bot, size: number, order: { string }, master: boolean): UiNode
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

local function sidebar(view: any, _props: SlotProps): UiNode?
	deps.animVersion()
	local list = sortedBots()
	local size = SIZES[deps.getPrefs().sidebarSize or "medium"] or SIZES.medium
	local order: { string } = {}
	for _, bot in list do
		table.insert(order, bot.id)
	end
	local tiles: { UiNode } = {}
	-- A fleet with no explicit main (or freshly recreated bots) still has a face for the role: the oldest bot wears
	-- the star until the Team tab names another one.
	local mainId = deps.getPrefs().mainBot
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
				deps.ctx:GetService("Dialog"):Open("new")
			end),
		}))
	end
	-- One horizontal line of bots, as the fleet is meant to read: no wrap, so the section's height never depends on
	-- a measured width. Past the section's width the row scrolls sideways instead of pushing Sessions down.
	local gap = if size >= 60 then 6 else 4
	-- The eyes follow the pointer across the whole bots section, not only on a tile: one grid behind everything,
	-- pinned to the section (it takes no room of its own), so the spaces around and between the bots count too.
	local bandRows: { UiNode } = {}
	if deps.getPrefs().followPointer ~= false and #tiles > 0 then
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
	return ui.col({ w = "full", gap = 0 }, {
		if #bandRows > 0 then ui.col({ key = "band", pin = { left = 0, right = 0, top = 0, bottom = 0 } }, bandRows) else ui.box({ key = "band", w = 0, h = 0 }),
		ui.text(deps.t("sidebar.title"), { size = 11, weight = "semibold", color = "text-weaker", px = 10, pt = 4 }),
		ui.row({ w = "full", gap = gap, px = 6, pt = 2, pb = 0, align = "center", scrollX = true }, tiles),
	})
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
		ui.field({ key = "instructions", editor = editors.instructions, multiline = true, h = 96, placeholder = deps.t("config.instructions.placeholder") }),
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
