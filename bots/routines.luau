--!strict
-- Routine schedules as people say them (OpenBot's routine triggers: daily, weekdays, weekly, every N hours, once, and
-- a raw cron for the rest), turned into OpenCode Automation triggers and back.

local R = {}

R.KINDS = { "daily", "weekdays", "weekly", "hours", "once", "cron" }
R.WEEKDAYS = { "1", "2", "3", "4", "5", "6", "0" } -- cron numbering, Monday first

export type Schedule = { kind: string, time: string?, weekday: string?, value: string? }

-- Where a routine's prompt goes. "subagent" starts an ephemeral agent session so the run does not fill the bot's
-- chat; "chat" keeps the old behaviour. A routine stored before this existed has no field, so a missing value reads
-- as "chat" and only a new routine takes the default.
R.RUN_IN = { "subagent", "chat" }
R.DEFAULT_RUN_IN = "subagent"

function R.runInOf(value: string?): string
	return if value == "subagent" then "subagent" else "chat"
end

local function hm(time: string?): (number?, number?)
	local h, m = string.match(time or "", "^%s*(%d%d?):(%d%d)%s*$")
	local hours, minutes = tonumber(h), tonumber(m)
	if hours == nil or minutes == nil or hours > 23 or minutes > 59 then
		return nil, nil
	end
	return hours, minutes
end

-- The automation trigger for a schedule, or nil and the reason.
function R.trigger(schedule: Schedule): (any?, string?)
	local kind = schedule.kind
	if kind == "daily" or kind == "weekdays" or kind == "weekly" then
		local h, m = hm(schedule.time)
		if h == nil or m == nil then
			return nil, "time"
		end
		local days = if kind == "daily" then "*" elseif kind == "weekdays" then "1-5" else (schedule.weekday or "1")
		return { type = "cron", cron = string.format("%d %d * * %s", m, h, days) }, nil
	elseif kind == "hours" then
		local n = tonumber(schedule.value or "")
		if n == nil or n <= 0 or n > 168 then
			return nil, "hours"
		end
		return { type = "every", every = tostring(math.floor(n)) .. (if n == 1 then " hour" else " hours") }, nil
	elseif kind == "once" then
		local at = string.match(schedule.value or "", "^%s*(%d%d%d%d%-%d%d%-%d%d[T ]%d%d:%d%d)%s*$")
		if at == nil then
			return nil, "once"
		end
		return { type = "at", at = (string.gsub(at, " ", "T")) }, nil
	end
	local cron = schedule.value or ""
	local fields = 0
	for _ in string.gmatch(cron, "%S+") do
		fields += 1
	end
	if fields ~= 5 then
		return nil, "cron"
	end
	return { type = "cron", cron = cron }, nil
end

-- A schedule read back from an automation's trigger (for automations made elsewhere: cron or the raw value).
function R.fromTrigger(trigger: any): Schedule
	if type(trigger) ~= "table" then
		return { kind = "cron", value = "" }
	end
	if trigger.type == "every" then
		local n = string.match(tostring(trigger.every or ""), "^(%d+)%s*hour")
		if n then
			return { kind = "hours", value = n }
		end
	elseif trigger.type == "at" then
		return { kind = "once", value = string.sub(tostring(trigger.at or ""), 1, 16) }
	elseif trigger.type == "cron" then
		local cron = tostring(trigger.cron or "")
		local m, h, dom, mon, dow = string.match(cron, "^(%d+) (%d+) (%S+) (%S+) (%S+)$")
		if m and h and dom == "*" and mon == "*" then
			local time = string.format("%02d:%02d", tonumber(h) or 0, tonumber(m) or 0)
			if dow == "*" then
				return { kind = "daily", time = time }
			elseif dow == "1-5" then
				return { kind = "weekdays", time = time }
			elseif string.match(dow, "^%d$") then
				return { kind = "weekly", time = time, weekday = dow }
			end
		end
		return { kind = "cron", value = cron }
	end
	return { kind = "cron", value = "" }
end

return R
