--!strict
--[[
	Config.luau  (shared: used by both the server and the clients)

	This is the ONE place for game settings ("constants").
	Instead of typing the number 4 in many scripts, every script reads
	Config.MAX_PLAYERS. To change a setting later, you only edit it here.

	Naming rule: settings are written in UPPER_SNAKE_CASE.

	The table is "frozen" at the bottom of this file, so no script can
	accidentally change a setting while the game is running.
]]

-- Declared here, assigned further down. (validate() needs to read Config, and Config
-- does not exist yet at this point, so the real function is attached below.)
local validateConfig: () -> ()

local Config = {
	GAME_NAME = "The Accounting Office",

	-- Players ---------------------------------------------------------------
	MAX_PLAYERS = 4, -- Game design limit. (Also set the place limit to 4 in Roblox game settings.)
	MIN_PLAYERS_TO_START = 1, -- 1 lets you test alone. Raise it later if you want.
	ALLOW_LATE_JOIN = true, -- Players may join mid-week if a slot is free. (Used in milestone 1B/1C/1D.)

	-- Lobby -----------------------------------------------------------------
	LOBBY_COUNTDOWN_SECONDS = 5, -- Whole seconds (1..60) after everyone is ready. (Used in milestone 1D.)

	-- Clock (all used in milestone 1E) ---------------------------------------
	REAL_SECONDS_PER_GAME_HOUR = 120, -- 1 in-game hour = 2 real minutes
	DEV_TIME_MULTIPLIER = 1, -- Speeds up time for testing. Will only work inside Roblox Studio.
	CLOCK_RESYNC_INTERVAL_SECONDS = 30, -- How often the server re-sends the clock to clients.

	-- Weekly schedule -------------------------------------------------------
	-- Hours use a 24-hour clock: 9 = 9 AM, 17 = 5 PM, 19 = 7 PM.
	-- Sunday is a rest day with no playable time, so it is intentionally NOT listed.
	-- After Saturday ends, the week is complete.
	SCHEDULE = {
		{ name = "Monday", startHour = 9, endHour = 17 },
		{ name = "Tuesday", startHour = 9, endHour = 17 },
		{ name = "Wednesday", startHour = 9, endHour = 17 },
		{ name = "Thursday", startHour = 9, endHour = 17 },
		{ name = "Friday", startHour = 9, endHour = 17 },
		{ name = "Saturday", startHour = 9, endHour = 19 },
	},

	-- Network protection (used from milestone 1B/1D) -------------------------
	RATE_LIMIT_MAX_REQUESTS = 5, -- A player may send at most this many requests...
	RATE_LIMIT_WINDOW_SECONDS = 2, -- ...within this many seconds.

	-- Logging ---------------------------------------------------------------
	DEBUG_LOGGING = true, -- true = show extra detailed messages in the Output window

	--[[
		Config.validate()
		Checks that the settings above make sense. The server calls this at startup,
		so a typo (for example MAX_PLAYERS = 40) is caught immediately with a clear
		message instead of causing strange bugs later.
	]]
	validate = function()
		validateConfig()
	end,
}

validateConfig = function()
	local function check(condition: boolean, message: string)
		if not condition then
			error("Invalid Config: " .. message, 0)
		end
	end

	-- A real, finite number. Rejects NaN, positive infinity and negative infinity.
	local function isFiniteNumber(value: unknown): boolean
		return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
	end

	local function isWholeNumber(value: unknown): boolean
		return isFiniteNumber(value) and (value :: number) % 1 == 0
	end

	check(
		type(Config.GAME_NAME) == "string" and string.match(Config.GAME_NAME, "%S") ~= nil,
		"GAME_NAME must be text that is not empty"
	)

	check(isWholeNumber(Config.MAX_PLAYERS), "MAX_PLAYERS must be a whole number")
	check(Config.MAX_PLAYERS >= 1 and Config.MAX_PLAYERS <= 4, "MAX_PLAYERS must be between 1 and 4")
	check(
		isWholeNumber(Config.MIN_PLAYERS_TO_START)
			and Config.MIN_PLAYERS_TO_START >= 1
			and Config.MIN_PLAYERS_TO_START <= Config.MAX_PLAYERS,
		"MIN_PLAYERS_TO_START must be a whole number from 1 up to MAX_PLAYERS"
	)
	check(type(Config.ALLOW_LATE_JOIN) == "boolean", "ALLOW_LATE_JOIN must be true or false")

	check(
		isWholeNumber(Config.LOBBY_COUNTDOWN_SECONDS)
			and Config.LOBBY_COUNTDOWN_SECONDS >= 1
			and Config.LOBBY_COUNTDOWN_SECONDS <= 60,
		"LOBBY_COUNTDOWN_SECONDS must be a whole number between 1 and 60"
	)
	check(
		isFiniteNumber(Config.REAL_SECONDS_PER_GAME_HOUR) and Config.REAL_SECONDS_PER_GAME_HOUR > 0,
		"REAL_SECONDS_PER_GAME_HOUR must be a normal number greater than 0"
	)
	check(
		isFiniteNumber(Config.DEV_TIME_MULTIPLIER) and Config.DEV_TIME_MULTIPLIER > 0,
		"DEV_TIME_MULTIPLIER must be a normal number greater than 0"
	)
	check(
		isFiniteNumber(Config.CLOCK_RESYNC_INTERVAL_SECONDS) and Config.CLOCK_RESYNC_INTERVAL_SECONDS > 0,
		"CLOCK_RESYNC_INTERVAL_SECONDS must be a normal number greater than 0"
	)
	check(
		isWholeNumber(Config.RATE_LIMIT_MAX_REQUESTS) and Config.RATE_LIMIT_MAX_REQUESTS >= 1,
		"RATE_LIMIT_MAX_REQUESTS must be a whole number of 1 or more"
	)
	check(
		isFiniteNumber(Config.RATE_LIMIT_WINDOW_SECONDS) and Config.RATE_LIMIT_WINDOW_SECONDS > 0,
		"RATE_LIMIT_WINDOW_SECONDS must be a normal number greater than 0"
	)
	check(type(Config.DEBUG_LOGGING) == "boolean", "DEBUG_LOGGING must be true or false")

	-- Schedule ---------------------------------------------------------------
	-- Treated as untrusted ("any") so that every check below really runs, even though
	-- the type system already knows what we wrote above.
	local schedule: any = Config.SCHEDULE
	check(type(schedule) == "table", "SCHEDULE must be a list")

	-- It must be a plain list 1, 2, 3, ... with no gaps and no extra named entries.
	local entryCount = 0
	for key in pairs(schedule) do
		check(
			isWholeNumber(key) and key >= 1,
			"SCHEDULE must be a plain list of days (found an entry that is not numbered 1, 2, 3...)"
		)
		entryCount += 1
	end
	check(entryCount >= 1, "SCHEDULE must list at least one day")
	check(entryCount == #schedule, "SCHEDULE must not have gaps (every number from 1 up must be used)")

	local seenNames: { [string]: boolean } = {}
	for index, day in ipairs(schedule) do
		local position = "SCHEDULE entry #" .. tostring(index)

		check(type(day) == "table", position .. " must be a table like { name = ..., startHour = ..., endHour = ... }")
		check(
			type(day.name) == "string" and string.match(day.name, "%S") ~= nil,
			position .. " needs a name that is not empty"
		)

		local dayName: string = day.name
		check(not seenNames[dayName], "SCHEDULE lists the day '" .. dayName .. "' more than once")
		seenNames[dayName] = true

		check(
			isFiniteNumber(day.startHour) and isFiniteNumber(day.endHour),
			"SCHEDULE day '" .. dayName .. "' needs normal numbers for startHour and endHour"
		)
		check(
			day.startHour >= 0 and day.endHour <= 24 and day.startHour < day.endHour,
			"SCHEDULE day '" .. dayName .. "' must have 0 <= startHour < endHour <= 24"
		)
	end
end

--[[
	Freezes a table and every table inside it, so nothing can be changed later.
	  * It keeps the original type (T in, same T out), so autocomplete and type checking still work.
	  * It skips tables that are already frozen (freezing one twice is an error in Luau),
	    but still looks inside them.
	  * It remembers which tables it has seen, so a table that contains itself cannot loop forever.
]]
local function deepFreeze<T>(value: T, visited: { [any]: boolean }?): T
	local target: any = value -- (a separate copy, so the type T of "value" is never narrowed)

	if type(target) ~= "table" then
		return value
	end

	local seen = visited or {}
	if seen[target] then
		return value
	end
	seen[target] = true

	if not table.isfrozen(target) then
		table.freeze(target)
	end

	for _, child in target do
		deepFreeze(child, seen)
	end

	return value
end

return deepFreeze(Config)