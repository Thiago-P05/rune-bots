--!strict
-- Luau port of the frame assembly of Open Bot Avatar (render.ts, effects.ts marks, eyes.ts v0.5.2, Dominik Scholz,
-- MIT): projects the cross-sections of an avatar's volume for a pose and writes the frame as SVG.
-- Ribbons (the hoops of a working or finished bot) are not drawn; everything else follows the library.

local Motion = require("./motion")

local F = {}

type Mat = { number }

local EYE_W, EYE_H, GAZE_X, GAZE_Y = 4, 11, 1.5, 1.1
local HAPPY_HALF, HAPPY_BASE, HAPPY_PEAK, HAPPY_STROKE = 0.72, 0.1, 0.42, 0.6
local SLICE_SCREEN_GAP_PX = 0.55
local MARK_FROM = 0.45
local INK = "#151515"

local function clamp(v: number, lo: number, hi: number): number
	return math.max(lo, math.min(hi, v))
end

local function smooth(u: number): number
	local x = clamp(u, 0, 1)
	return x * x * (3 - 2 * x)
end

local function mul(m: Mat, n: Mat): Mat
	return {
		m[1] * n[1] + m[3] * n[2], m[2] * n[1] + m[4] * n[2],
		m[1] * n[3] + m[3] * n[4], m[2] * n[3] + m[4] * n[4],
		m[1] * n[5] + m[3] * n[6] + m[5], m[2] * n[5] + m[4] * n[6] + m[6],
	}
end

local function translate(x: number, y: number): Mat
	return { 1, 0, 0, 1, x, y }
end

local function about(x: number, y: number, m: Mat): Mat
	return mul(translate(x, y), mul(m, translate(-x, -y)))
end

local function mat(m: Mat): string
	return string.format("matrix(%.4f %.4f %.4f %.4f %.2f %.2f)", m[1], m[2], m[3], m[4], m[5], m[6])
end

type View = { cY: number, sY: number, cP: number, sP: number, facing: number }

local function viewBasis(yaw: number, pitch: number): View
	local cY, cP = math.cos(yaw), math.cos(pitch)
	return { cY = cY, sY = math.sin(yaw), cP = cP, sP = math.sin(pitch), facing = cY * cP }
end

local function planeMatrix(v: View, z: number, cx: number, cy: number): Mat
	return {
		v.cY, v.sY * v.sP, 0, v.cP,
		cx - v.cY * cx + v.sY * z,
		cy - v.cP * cy - v.sY * v.sP * cx - v.cY * v.sP * z,
	}
end

local function sidePlaneMatrix(v: View, x0: number, cx: number, cy: number): Mat
	return { -v.sY, v.cY * v.sP, 0, v.cP, cx + v.cY * (x0 - cx), cy - v.cP * cy + v.sY * v.sP * (x0 - cx) }
end

local function fmt(n: number): string
	local r = math.floor(n * 100 + 0.5) / 100
	if r == 0 then
		return "0"
	end
	return tostring(r)
end

local function eyeMarkup(rig: any, pose: Motion.Pose): ({ string }, number, number)
	local s = rig.eyeScale
	local w, h = EYE_W * s, EYE_H * s
	local r = rig.range
	local dx = pose.gazeX * (if pose.gazeX >= 0 then r.right else r.left) * GAZE_X * s
	local dy = pose.gazeY * (if pose.gazeY >= 0 then r.down else r.up) * GAZE_Y * s
	local arc = clamp(pose.arc, 0, 1)
	local slit = clamp(pose.slit, 0, 1 - arc)
	local out: { string } = {}
	for i = 1, 2 do
		local spacing = rig.eyes.spacing
		local ex = rig.eyes.x + (if i == 1 then -spacing / 2 else spacing / 2) + dx
		local ey = rig.eyes.y + dy
		local squint = if i == 1 then pose.squintL else pose.squintR
		local open = math.max(h * math.max(0.09, (1 - pose.blink) * (1 - squint * 0.4)), w * 0.55)
		local shift = (h - open) * 0.18
		local parts: { string } = {}
		if arc < 1 then
			local cy = ey + shift
			local weight = 1 - arc - slit
			if weight > 0 then
				local opacity = if weight < 1 then string.format(' opacity="%.2f"', weight) else ""
				table.insert(parts, string.format('<rect x="%s" y="%s" width="%s" height="%s" rx="%s" fill="%s"%s/>', fmt(ex - w / 2), fmt(cy - open / 2), fmt(w), fmt(open), fmt(math.min(w, open) / 2), INK, opacity))
			end
			if slit > 0 then
				local length = w * 1.9
				local thick = w * 0.5 * clamp(open / h, 0.3, 1)
				local opacity = if slit < 1 then string.format(' opacity="%.2f"', slit) else ""
				table.insert(parts, string.format('<rect x="%s" y="%s" width="%s" height="%s" rx="%s" fill="%s" transform="rotate(11.5 %s %s)"%s/>', fmt(ex - length / 2), fmt(cy - thick / 2), fmt(length), fmt(thick), fmt(thick / 2), INK, fmt(ex), fmt(cy), opacity))
			end
		end
		if arc > 0 then
			local hw = w * HAPPY_HALF
			local base = ey + h * HAPPY_BASE
			local opacity = if arc < 1 then string.format(' opacity="%.2f"', arc) else ""
			table.insert(parts, string.format('<path d="M%s %sQ%s %s %s %s" fill="none" stroke="%s" stroke-width="%s" stroke-linecap="round"%s/>', fmt(ex - hw), fmt(base), fmt(ex), fmt(ey - h * HAPPY_PEAK), fmt(ex + hw), fmt(base), INK, fmt(w * HAPPY_STROKE), opacity))
		end
		table.insert(out, table.concat(parts))
	end
	return out, dx, dy
end

type Item = { depth: number, order: number, kind: string, idx: number, m: Mat, svg: string, outline: boolean }

-- Returns the SVG body (defs, body group, eyes, marks) as pieces so a material can dress the slices.
function F.svg(rig: any, pose: Motion.Pose, time: number, size: number, color: string, dress: (uses: { string }, fronts: { string }, color: string, levels: { number }) -> (string, string)): string
	local b = rig.bounds
	local cx, cy = (b.minX + b.maxX) / 2, (b.minY + b.maxY) / 2
	local v = viewBasis(pose.yaw, pose.pitch)
	local stackZ = math.abs(v.cY) >= math.abs(v.sY)
	local rootRot = pose.roll * math.pi / 180
	local bx, by = cx, b.maxY
	local root = mul(translate(0, pose.lift), about(bx, by, mul({ math.cos(rootRot), math.sin(rootRot), -math.sin(rootRot), math.cos(rootRot), 0, 0 }, { pose.sx, 0, 0, pose.sy, 0, 0 })))

	-- bodyScale: how much of the body is left while it gives way to a mark.
	local markSum = 0.0
	local grown = false
	for _, m in pose.marks do
		markSum += m.weight
		if smooth((clamp(m.weight, 0, 1) - MARK_FROM) / (1 - MARK_FROM)) > 0 then
			grown = true
		end
	end
	local function left(weight: number): number
		return 1 - smooth(clamp(weight, 0, 1) / 0.55)
	end
	local body = left(markSum)
	if not grown then
		body = math.max(body, left(MARK_FROM))
	end
	local shrink: Mat? = if body > 0 and body < 1 then about(cx, cy, { body, 0, 0, body, 0, 0 }) else nil
	local function place(m: Mat): Mat
		return if shrink then mul(shrink, m) else m
	end

	local used: { [number]: boolean } = {}
	local items: { Item } = {}
	local sweep = if stackZ then math.sqrt(v.sY * v.sY + (v.cY * v.sP) ^ 2) else 0
	local insetScale = math.min(math.abs(v.cY), math.abs(v.cP))
	local minShift = 0.0
	if size > 0 and stackZ then
		minShift = if sweep > 1e-4 then SLICE_SCREEN_GAP_PX * 100 / (size * sweep) else math.huge
	end
	local order = 0
	if body > 0 then
		for _, part in rig.parts do
			local slices = if stackZ then part.z else part.x
			local count = #slices
			local lastAt = -math.huge
			for j, s in slices do
				local at, inset = s[2], s[3]
				local visible = (not stackZ) or inset <= 0 or math.abs(at) * sweep > inset * insetScale
				if visible then
					local keep = true
					if minShift > 0 then
						local essential = (at == 0 and inset == 0) or j == 1 or j == count
						if not essential and at - lastAt < minShift then
							keep = false
						else
							lastAt = at
						end
					end
					if keep then
						order += 1
						used[s[1]] = true
						local m = if stackZ then planeMatrix(v, at, cx, cy) else sidePlaneMatrix(v, at, cx, cy)
						local depth = if stackZ then v.facing * at else -v.sY * v.cP * at
						table.insert(items, { depth = depth, order = order, kind = "slice", idx = s[1], m = place(m), svg = "", outline = stackZ and at == 0 and inset == 0 })
					end
				end
			end
		end
		-- Eyes sort in with the slices by depth (render.ts flatFrameFrom).
		local eyes, gdx, gdy = eyeMarkup(rig, pose)
		for i = 1, 2 do
			local plane = rig.eyePlanes[i]
			local facingEye = v.sP * -plane.dzdy + v.cP * (-v.sY * -plane.dzdx + v.cY)
			if facingEye > 1e-6 then
				local m = planeMatrix(v, plane.z - plane.x * plane.dzdx - plane.y * plane.dzdy, cx, cy)
				m[1] += v.sY * plane.dzdx
				m[2] -= v.cY * v.sP * plane.dzdx
				m[3] += v.sY * plane.dzdy
				m[4] -= v.cY * v.sP * plane.dzdy
				local halfW = EYE_W * rig.eyeScale * (if pose.arc <= 0 and pose.slit <= 0 then 0.5 else HAPPY_HALF + 0.5 * HAPPY_STROKE)
				local xDepth = -v.sY * v.cP
				local ez = plane.z + gdx * plane.dzdx + gdy * plane.dzdy
				local eyeX = rig.eyes.x + (if i == 1 then -rig.eyes.spacing / 2 else rig.eyes.spacing / 2)
				local depth = if stackZ
					then v.facing * ez + math.abs(v.facing) * (math.abs(plane.dzdx) * halfW + math.abs(plane.dzdy) * EYE_H * rig.eyeScale / 2)
					else xDepth * (eyeX + gdx) + math.abs(xDepth) * halfW
				order += 1
				table.insert(items, { depth = depth + 1e-6, order = order, kind = "eye", idx = i, m = place(m), svg = eyes[i], outline = false })
			end
		end
		table.sort(items, function(a: Item, c: Item): boolean
			if a.depth ~= c.depth then
				return a.depth < c.depth
			end
			return a.order < c.order
		end)
	end

	local defs: { string } = {}
	for idx in used do
		if idx > 0 then
			table.insert(defs, string.format('<path id="p%d" d="%s"/>', idx, rig.paths[idx]))
		end
	end

	-- The slices are dressed as one run; eyes in front of a slice stay in order by closing the run around them.
	local runs: { string } = {}
	local extraDefs = ""
	local uses: { string } = {}
	local fronts: { string } = {}
	local levels: { number } = {}
	local lo, hi = math.huge, -math.huge
	for _, it in items do
		if it.kind == "slice" then
			lo = math.min(lo, it.depth)
			hi = math.max(hi, it.depth)
		end
	end
	local span = if hi > lo then hi - lo else 1
	local function flush()
		if #uses > 0 then
			if #fronts == 0 then
				table.insert(fronts, uses[#uses])
			end
			local markup, more = dress(uses, fronts, color, levels)
			fronts = {}
			levels = {}
			extraDefs ..= more
			table.insert(runs, markup)
			uses = {}
		end
	end
	local lastSlice = 0
	for i, it in items do
		if it.kind == "slice" then
			lastSlice = i
		end
	end
	for i, it in items do
		if it.kind == "slice" then
			local use = string.format('<use href="#p%d" transform="%s"/>', it.idx, mat(it.m))
			table.insert(uses, use)
			-- How near the viewer the slice is, 0 (back) to 1 (front): materials shade by it.
			table.insert(levels, (it.depth - lo) / span)
			if it.outline then
				table.insert(fronts, use)
			end
		else
			flush()
			table.insert(runs, string.format('<g transform="%s">%s</g>', mat(it.m), it.svg))
		end
	end
	flush()

	local marks: { string } = {}
	local unit = clamp(math.min(b.maxX - b.minX, b.maxY - b.minY), 34, 78)
	local markTime = time + Motion.noise(rig.seed, 9) * 10
	for _, m in pose.marks do
		local g = smooth((clamp(m.weight, 0, 1) - MARK_FROM) / (1 - MARK_FROM))
		if g > 0 then
			for _, part in Motion.markParts(m.id, unit, markTime) do
				local px, py = cx + part.x * g, cy + part.y * g
				local turn = { math.cos(part.turn), math.sin(part.turn), -math.sin(part.turn), math.cos(part.turn), 0, 0 }
				local matrix = mul(about(cx, cy, turn), mul(translate(px, py), { part.scale * g, 0, 0, part.scale * g, 0, 0 }))
				table.insert(marks, string.format('<path d="%s" transform="%s"/>', part.d, mat(matrix)))
			end
		end
	end

	return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="-6 -6 112 112" width="' .. tostring(size) .. '" height="' .. tostring(size) .. '">'
		.. "<defs>" .. table.concat(defs) .. extraDefs .. "</defs>"
		.. '<g transform="' .. mat(root) .. '">' .. table.concat(runs) .. "</g>"
		.. '<g fill="' .. color .. '">' .. table.concat(marks) .. "</g></svg>"
end

return F
