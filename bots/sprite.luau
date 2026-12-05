--!strict
-- An animated avatar as a native node: one ui.image whose source is the frame the Luau port of Open Bot Avatar draws
-- for the bot's state at this moment (avatar.luau / frame.luau). Icon-only: no text beside it.

local ui = require("@opencode/ui")
local Avatar = require("./avatar")
local Motion = require("./motion")

local S = {}

export type Args = {
	key: string,
	avatar: string,
	material: string,
	color: string,
	state: string,
	size: number,
	t: number,
	age: number,
	blend: Motion.Blend?,
	gaze: Motion.Gaze?,
	hover: boolean?,
	selected: boolean?,
	onPress: UiHandler?,
	onHover: UiHandler?,
	label: string?,
	help: string?,
	pad: number?,
	still: boolean?,
	-- Draws the avatar larger than its box and lets the frame clip the transparent margin around it: the art fills
	-- the box instead of floating in it. Keep it at or under 1.2 so no pose or mark is cut.
	zoom: number?,
}

function S.node(args: Args): UiNode
	local pad = args.pad or 3
	local box = args.size + pad * 2
	local draw = if args.zoom ~= nil then math.max(1, math.floor(args.size * args.zoom + 0.5)) else args.size
	local gaze: Motion.Gaze? = args.gaze or (if args.hover then { x = 0, y = 0.1, weight = 1 } else nil)
	local px = math.ceil(draw * 2)
	local input: Motion.Input = {
		seed = 0,
		time = if args.still then 0 else args.t,
		state = args.state,
		age = args.age,
		gaze = gaze,
		blend = args.blend,
	}
	-- Stills go through Avatar.frame as a data URL: the host stores those source-keyed (deduped by content hash)
	-- on a separate budget, outside the per-plugin VM image cap that evicts FromSvg ids beyond 32 live images.
	-- Animated sprites keep the decoded-id stream, where a shown frame can serve while the next one decodes.
	local url: string? = if args.still then Avatar.frame(args.avatar, args.material, args.color, input, px) else nil
	local image: any = if args.still then nil else Avatar.stream(args.avatar, args.material, args.color, input, px, false)
	local body: UiNode
	if url ~= nil then
		body = ui.image({ key = "body", src = url, w = draw, h = draw, label = args.label })
	elseif image ~= nil then
		body = ui.image({ key = "body", image = image, w = draw, h = draw, label = args.label })
	else
		body = ui.box({ key = "body", w = draw, h = draw })
	end
	return ui.frame({
		key = args.key,
		w = box,
		h = box,
		center = true,
		clip = args.zoom ~= nil,
		radius = 8,
		fill = if args.selected then "surface-3" else nil,
		selected = if args.selected then true else nil,
		border = if args.selected then "border-strong" else nil,
		borderWidth = if args.selected then 2 else nil,
		hover = if args.onPress then "surface-hover" else nil,
		press = if args.onPress then "surface-press" else nil,
		onPress = args.onPress,
		onHover = args.onHover,
		label = args.label,
		help = args.help,
	}, { body })
end

return S
