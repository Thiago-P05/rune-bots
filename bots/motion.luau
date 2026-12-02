--!strict
-- Luau port of the pose model of Open Bot Avatar (motion.ts, marks.ts v0.5.2, Dominik Scholz, MIT).
-- A pose is a pure function of (seed, time, state, mood, gaze): any frame reproduces exactly.

local M = {}

M.STATES = { "idle", "thinking", "working", "waiting", "blocked", "done" }

export type Mark = { id: string, weight: number }
export type Pose = {
	yaw: number,
	pitch: number,
	roll: number,
	lift: number,
	sx: number,
	sy: number,
	gazeX: number,
	gazeY: number,
	blink: number,
	squintL: number,
	squintR: number,
	arc: number,
	slit: number,
	ribbons: number,
	cage: number,
	sweep: number,
	marks: { Mark },
}

export type Gaze = { x: number, y: number, weight: number }
export type Blend = { state: string, mood: string, age: number, t: number }
export type Input = {
	seed: number,
	time: number,
	state: string,
	mood: string?,
	age: number?,
	gaze: Gaze?,
	blend: Blend?,
}

M.BASE_YAW = -0.3
M.BASE_PITCH = 0.2
local LOOK_YAW = 0.32
local LOOK_PITCH = 0.18
local LOOK_EYES = 0.7
local TAU = math.pi * 2

local function clamp(v: number, lo: number, hi: number): number
	return math.min(hi, math.max(lo, v))
end

local function smooth(u: number): number
	local x = clamp(u, 0, 1)
	return x * x * (3 - 2 * x)
end

local function mix(a: number, b: number, k: number): number
	return a + (b - a) * k
end

local function imul(a: number, b: number): number
	a = a % 4294967296
	b = b % 4294967296
	local ah = math.floor(a / 65536)
	local al = a % 65536
	return (al * b + ((ah * b) % 65536) * 65536) % 4294967296
end

local function noise(seed: number, n: number): number
	local h = bit32.bxor(seed, imul(math.floor(n), 0x9e3779b1))
	h = imul(bit32.bxor(h, bit32.rshift(h, 16)), 0x85ebca6b)
	h = imul(bit32.bxor(h, bit32.rshift(h, 13)), 0xc2b2ae35)
	h = bit32.bxor(h, bit32.rshift(h, 16))
	return h / 4294967296
end

M.noise = noise

function M.hash(s: string): number
	local h = 2166136261
	for i = 1, #s do
		h = imul(bit32.bxor(h, string.byte(s, i)), 16777619)
	end
	return h
end

local function blinkAt(seed: number, t: number): number
	local SLOT, DUR = 4.2, 0.19
	local slot = math.floor(t / SLOT)
	local closure = 0.0
	for _, s in { slot - 1, slot } do
		local start = s * SLOT + 0.5 + noise(seed, s * 2) * 2.9
		local starts = { start }
		if noise(seed, s * 2 + 1) > 0.8 then
			table.insert(starts, start + 0.34)
		end
		for _, b in starts do
			local u = (t - b) / DUR
			if u > 0 and u < 1 then
				closure = math.max(closure, math.sin(math.pi * u))
			end
		end
	end
	return closure
end

local function wanderAt(seed: number, t: number): (number, number)
	local SLOT = 1.9
	local s = math.floor(t / SLOT)
	local function target(k: number): (number, number)
		if noise(seed, 1000 + k * 3) < 0.4 then
			return 0, 0
		end
		return (noise(seed, 1001 + k * 3) * 2 - 1) * 0.6, (noise(seed, 1002 + k * 3) * 2 - 1) * 0.35
	end
	local ax, ay = target(s - 1)
	local bx, by = target(s)
	local e = smooth((t - s * SLOT) / 0.16)
	return ax + (bx - ax) * e, ay + (by - ay) * e
end

local function dartAt(seed: number, t: number): (number, number)
	local SLOT = 0.62
	local s = math.floor(t / SLOT)
	local function target(k: number): (number, number)
		return (noise(seed, 2001 + k * 3) * 2 - 1) * 0.8, 0.1 + noise(seed, 2002 + k * 3) * 0.5
	end
	local ax, ay = target(s - 1)
	local bx, by = target(s)
	local e = smooth((t - s * SLOT) / 0.12)
	return mix(ax, bx, e), mix(ay, by, e)
end

local WORK_FIRST_S, WORK_FIRST_JITTER_S, WORK_GAP_S, WORK_JITTER_S, WORK_TURN_S, WORK_EASE = 1.2, 1.2, 7.5, 1.5, 1.5, 6.2

local function workTurn(seed: number, age: number): number?
	local first = WORK_FIRST_S + WORK_FIRST_JITTER_S * noise(seed, 41)
	if age < first then
		return nil
	end
	local n = math.floor((age - first) / WORK_GAP_S)
	for _, k in { n, n - 1 } do
		if k >= 0 then
			local start = first + k * WORK_GAP_S + (if k ~= 0 then WORK_JITTER_S * noise(seed, 60 + k) else 0)
			if age >= start and age < start + WORK_TURN_S then
				return age - start
			end
		end
	end
	return nil
end

local function near(angle: number): number
	return angle - TAU * math.floor(angle / TAU + 0.5)
end

local DONE_TURN_S, DONE_CYCLE_S, DONE_SWEEPS, DONE_DRAW_IN_S = 3.87, 6.2, 9, 0.5
local CELEBRATION_END_S = 3.79
local CELEBRATION_SPEED = (DONE_SWEEPS * TAU + 0.5) / 2.4625

local function celebration(t: number): number
	local v = CELEBRATION_SPEED
	if t <= 0 then
		return 0
	end
	if t < 0.24 then
		return -0.25 * (1 - math.cos(math.pi * t / 0.24))
	end
	if t < 0.54 then
		return -0.5 + v * (t - 0.24) ^ 2 / 0.6
	end
	if t < 2.54 then
		return -0.5 + v * (t - 0.39)
	end
	if t < CELEBRATION_END_S then
		return -0.5 + v * 2.15 + 1.25 * v * (1 - (1 - (t - 2.54) / 1.25) ^ 4) / 4
	end
	return DONE_SWEEPS * TAU
end

local function copy(p: Pose): Pose
	return table.clone(p)
end

type Ctx = {
	seed: number,
	time: number,
	t: number,
	age: number?,
	mood: string,
	sway: number,
	base: Pose,
}

local function wave(ctx: Ctx, period: number, phase: number?): number
	return math.sin(TAU * ctx.t / period + (phase or 0))
end

local function rest(ctx: Ctx, pace: number): Pose
	local pose = copy(ctx.base)
	local t = ctx.t
	pose.yaw += 0.07 * ctx.sway * wave(ctx, 6.1 * pace)
	pose.pitch += 0.04 * ctx.sway * wave(ctx, 4.7 * pace, 1)
	pose.roll = 1.6 * wave(ctx, 5.3 * pace, 2)
	pose.lift = -0.45 * (1 - math.cos(TAU * t / (3.4 * pace)))
	local breath = wave(ctx, 3.4 * pace, -math.pi / 2)
	pose.sy = 1 + 0.012 * breath
	pose.sx = 1 - 0.008 * breath
	pose.blink = blinkAt(ctx.seed, t)
	pose.gazeX, pose.gazeY = wanderAt(ctx.seed, t)
	return pose
end

local function statePose(input: Input): Pose
	local seed, state = input.seed, input.state
	local mood = input.mood or "neutral"
	local t = input.time + noise(seed, 7) * 10
	local gaze = input.gaze
	local weight = if gaze then clamp(gaze.weight, 0, 1) else 0
	local base: Pose = {
		yaw = M.BASE_YAW, pitch = M.BASE_PITCH, roll = 0, lift = 0, sx = 1, sy = 1,
		gazeX = 0, gazeY = 0, blink = 0, squintL = 0, squintR = 0,
		arc = if mood == "happy" then 1 else 0, slit = 0, ribbons = 0, cage = 0, sweep = 0, marks = {},
	}
	local ctx: Ctx = { seed = seed, time = input.time, t = t, age = input.age, mood = mood, sway = 1 - 0.7 * weight, base = base }
	local pose: Pose
	if state == "thinking" then
		pose = copy(base)
		pose.yaw += 0.12 + 0.05 * ctx.sway * wave(ctx, 7.3)
		pose.pitch += 0.08
		pose.roll = -5 + 1.4 * wave(ctx, 4.1)
		pose.lift = -0.5 * (1 - math.cos(TAU * t / 5.2))
		pose.gazeX = 0.55 + 0.3 * wave(ctx, 5.6)
		pose.gazeY = -0.8
		pose.squintL = 0.22
		pose.squintR = 0.32 + 0.1 * wave(ctx, 3.1)
		pose.blink = blinkAt(seed, t * 0.7)
		pose.marks = { { id = "dots", weight = 1 } }
	elseif state == "working" then
		pose = copy(base)
		local beat = wave(ctx, 0.7)
		pose.yaw += 0.08 * ctx.sway * wave(ctx, 2.3, 0.4)
		pose.pitch -= 0.05
		pose.roll = 3 + 0.6 * beat
		pose.lift = -0.3 * (0.5 + 0.5 * beat)
		pose.sy = 0.99 - 0.008 * beat
		pose.sx = 1.005 + 0.005 * beat
		pose.squintL = 0.25
		pose.squintR = 0.25
		pose.gazeX, pose.gazeY = dartAt(seed, t)
		pose.blink = blinkAt(seed, t * 1.3)
		local age = math.max(0, input.age or input.time)
		local into = workTurn(seed, age)
		if into then
			local e = WORK_EASE * into
			local turn = TAU * (1 - (1 + e) * math.exp(-e))
			local swell = math.sin(turn / 2)
			pose.ribbons = clamp(into / 0.16, 0, 1) * clamp((WORK_TURN_S - into) / 0.5, 0, 1)
			pose.sweep = turn
			pose.yaw += 0.22 * swell
			pose.roll += 3 * swell
			pose.lift -= 1.2 * swell
			pose.gazeX = clamp(pose.gazeX * (1 - swell) - 0.85 * math.sin(turn), -1, 1)
			pose.gazeY = pose.gazeY * (1 - swell) - 0.3 * swell
		end
	elseif state == "waiting" then
		pose = copy(base)
		local p = (t % 6.5) / 6.5
		local sigh = math.sin(TAU * clamp(p / 0.33, 0, 1))
		pose.yaw += 0.04 * ctx.sway * wave(ctx, 7.4)
		pose.pitch += 0.02 + 0.03 * sigh
		pose.roll = 7 + 1.2 * wave(ctx, 6.4, 2)
		pose.lift = -0.3 * (1 - math.cos(TAU * t / 6.5))
		pose.sy = 1 + 0.025 * sigh
		pose.sx = 1 - 0.012 * sigh
		pose.gazeX = 0.5 + 0.15 * wave(ctx, 8.2)
		pose.gazeY = 0.1
		pose.slit = 1 - base.arc
		pose.blink = blinkAt(seed, t * 0.6)
	elseif state == "blocked" then
		pose = copy(base)
		pose.sy = 1.02
		pose.sx = 0.99
		pose.marks = { { id = "bang", weight = 1 } }
	elseif state == "done" then
		pose = rest(ctx, 1.25)
		local age = math.max(0, input.age or DONE_TURN_S)
		local length = DONE_CYCLE_S * (1 + 0.15 * noise(seed, 31))
		local cycle = math.floor(age / length)
		local since = age - cycle * length
		if since < DONE_TURN_S then
			local swell = math.sin(math.pi * since / DONE_TURN_S)
			local way = if cycle % 2 == 1 then -1 else 1
			local sweep = celebration(since) * way
			pose.yaw += near(sweep / 3)
			pose.lift -= 2.2 * swell
			pose.sy += 0.04 * swell
			pose.ribbons = clamp(since / 0.1, 0, 1) * clamp((DONE_TURN_S - since) / DONE_DRAW_IN_S, 0, 1)
			pose.cage = 1
			pose.sweep = way * math.max(0, celebration(since))
		end
	else
		if mood ~= "happy" then
			pose = rest(ctx, 1)
		else
			pose = copy(base)
			local period = 0.92
			local p = ((t % period) + period) % period / period
			local air = 4 * p * (1 - p)
			local land = clamp(1 - math.min(p, 1 - p) / 0.12, 0, 1)
			pose.lift = -3.2 * air
			pose.sy = 1 - 0.09 * land + 0.03 * air
			pose.sx = 1 + 0.07 * land - 0.015 * air
			pose.roll = 4.5 * wave(ctx, period * 2)
			pose.yaw += 0.1 * wave(ctx, period * 2, 0.6)
		end
	end

	if gaze and weight > 0 then
		local follow = weight * (1 - pose.arc)
		pose.gazeX = mix(pose.gazeX, gaze.x * LOOK_EYES, follow)
		pose.gazeY = mix(pose.gazeY, gaze.y * LOOK_EYES, follow)
		pose.yaw += weight * (gaze.x * LOOK_YAW - M.BASE_YAW)
		pose.pitch += weight * (-gaze.y * LOOK_PITCH - M.BASE_PITCH / 2)
	end
	return pose
end

local function blendMarks(a: { Mark }, b: { Mark }, k: number): { Mark }
	local ids: { [string]: boolean } = {}
	for _, m in a do ids[m.id] = true end
	for _, m in b do ids[m.id] = true end
	local function weight(list: { Mark }, id: string): number
		for _, m in list do
			if m.id == id then return m.weight end
		end
		return 0
	end
	local out: { Mark } = {}
	for id in ids do
		local w = mix(weight(a, id), weight(b, id), k)
		if w > 0 then
			table.insert(out, { id = id, weight = w })
		end
	end
	table.sort(out, function(x: Mark, y: Mark): boolean return x.id < y.id end)
	return out
end

local function blendPoses(a: Pose, b: Pose, t: number): Pose
	local k = clamp(t, 0, 1)
	local both = a.ribbons > 0 and b.ribbons > 0
	return {
		yaw = mix(a.yaw, b.yaw, k), pitch = mix(a.pitch, b.pitch, k), roll = mix(a.roll, b.roll, k), lift = mix(a.lift, b.lift, k),
		sx = mix(a.sx, b.sx, k), sy = mix(a.sy, b.sy, k), gazeX = mix(a.gazeX, b.gazeX, k), gazeY = mix(a.gazeY, b.gazeY, k),
		blink = mix(a.blink, b.blink, k), squintL = mix(a.squintL, b.squintL, k), squintR = mix(a.squintR, b.squintR, k),
		arc = mix(a.arc, b.arc, k), slit = mix(a.slit, b.slit, k),
		ribbons = mix(a.ribbons, b.ribbons, k),
		cage = if both then mix(a.cage, b.cage, k) elseif a.ribbons > 0 then a.cage else b.cage,
		sweep = if both then mix(a.sweep, b.sweep, k) elseif a.ribbons > 0 then a.sweep else b.sweep,
		marks = blendMarks(a.marks, b.marks, k),
	}
end

-- computePose: the state's pose, eased from the previous state's while input.blend.t < 1.
function M.pose(input: Input): Pose
	local pose = statePose(input)
	local blend = input.blend
	if not blend or blend.t >= 1 then
		return pose
	end
	local age = if blend.state == input.state then input.age else blend.age
	local before = statePose({ seed = input.seed, time = input.time, state = blend.state, mood = blend.mood, age = age, gaze = input.gaze })
	return blendPoses(before, pose, blend.t)
end

-- Marks (marks.ts): the parts of the thinking dots and the blocked exclamation, in the body's mark unit.
local function circle(r: number): string
	return string.format("M%.2f 0A%.2f %.2f 0 1 1 %.2f 0A%.2f %.2f 0 1 1 %.2f 0Z", r, r, r, -r, r, r, r)
end

local function capsule(w: number, h: number): string
	local r = w / 2
	local y = h / 2 - r
	return string.format("M%.2f %.2fA%.2f %.2f 0 0 1 %.2f %.2fL%.2f %.2fA%.2f %.2f 0 0 1 %.2f %.2fZ", -r, -y, r, r, r, -y, r, y, r, r, -r, y)
end

export type MarkPart = { shape: string, d: string, x: number, y: number, turn: number, scale: number }

function M.markParts(id: string, unit: number, time: number): { MarkPart }
	local u, t = unit, time
	if id == "bang" then
		local barW, barH, dot, gap = 0.21 * u, 0.5 * u, 0.115 * u, 0.1 * u
		local total = barH + gap + 2 * dot
		local p = (t % 2.6) / 2.6
		local alarm = if p < 0.3 then p / 0.3 else 1
		local jump = math.sin(math.pi * alarm)
		local turn = 0.2 * math.sin(TAU * 3 * alarm) * (1 - alarm)
		local lift = -0.09 * u * jump
		local barY = -total / 2 + barH / 2
		local dotY = total / 2 - dot
		return {
			{ shape = "bar", d = capsule(barW, barH), x = 0, y = barY + lift, turn = turn, scale = 1 },
			{ shape = "dot", d = circle(dot), x = 0, y = dotY + lift * 0.45, turn = turn, scale = 1 },
		}
	end
	local r, step = 0.1 * u, 0.31 * u
	local parts: { MarkPart } = {}
	for i = 0, 2 do
		local p = ((t - i * 0.17) % 1.25) / 1.25
		local hop = if p < 0.4 then math.sin(math.pi * (p / 0.4)) else 0
		table.insert(parts, { shape = "dot3", d = circle(r), x = (i - 1) * step, y = -0.16 * u * hop, turn = 0, scale = 1 + 0.12 * hop })
	end
	return parts
end

return M
