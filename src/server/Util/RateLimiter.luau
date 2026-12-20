--!strict
--[[
	RateLimiter.luau  (server utility)

	Prevents a client from flooding the server with too many RemoteEvent calls.
	Each player has SEPARATE request counters for each action name (for example,
	"ClientReady" and "SetReady" are tracked independently so using one action
	does not block another).

	WHERE IT LIVES:
		ServerScriptService.Server.Util.RateLimiter

	HOW TO USE IT:
		local RateLimiter = require(script.Parent.Parent.Util.RateLimiter)

		-- Default limits from Config (5 requests per 2 seconds):
		if not RateLimiter.check(player.UserId, "ClientReady") then
			return -- Player sent too many requests; ignore this one.
		end

		-- Optional custom limit for a specific action (e.g., 2 requests per 5 seconds):
		if not RateLimiter.check(player.UserId, "SpecialAction", 2, 5) then
			return
		end

		-- When a player leaves the server:
		RateLimiter.clearPlayer(player.UserId)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)

type ActionBuckets = { [string]: { number } }

-- Structure: playerBuckets[userId][actionName] = { timestamp1, timestamp2, ... }
local playerBuckets: { [number]: ActionBuckets } = {}

local RateLimiter = {}

local function isFinitePositiveNumber(value: unknown): boolean
	return type(value) == "number" and value == value and value > 0 and value ~= math.huge
end

local function isPositiveWholeNumber(value: unknown): boolean
	return isFinitePositiveNumber(value) and (value :: number) % 1 == 0
end

--[[
	RateLimiter.check(userId, actionName, maxRequests?, windowSeconds?) -> boolean
	Returns true if the request is allowed, or false if the player exceeded the limit.
	Uses a sliding time window based on os.clock().
]]
function RateLimiter.check(
	userId: number,
	actionName: string,
	maxRequests: number?,
	windowSeconds: number?
): boolean
	if type(userId) ~= "number" or type(actionName) ~= "string" or actionName == "" then
		return false
	end

	local limit = if maxRequests ~= nil and isPositiveWholeNumber(maxRequests)
		then maxRequests
		else Config.RATE_LIMIT_MAX_REQUESTS

	local window = if windowSeconds ~= nil and isFinitePositiveNumber(windowSeconds)
		then windowSeconds
		else Config.RATE_LIMIT_WINDOW_SECONDS

	local now = os.clock()

	local userActions = playerBuckets[userId]
	if userActions == nil then
		userActions = {}
		playerBuckets[userId] = userActions
	end

	local timestamps = userActions[actionName]
	if timestamps == nil then
		timestamps = {}
		userActions[actionName] = timestamps
	end

	-- Remove timestamps that are older than the sliding time window.
	local kept: { number } = {}
	for _, timestamp in timestamps do
		if (now - timestamp) < window then
			table.insert(kept, timestamp)
		end
	end
	userActions[actionName] = kept

	if #kept >= limit then
		return false
	end

	table.insert(kept, now)
	return true
end

--[[
	RateLimiter.clearPlayer(userId)
	Deletes all stored rate-limit history for a player.
	Call this whenever a player leaves the server to prevent memory leaks.
]]
function RateLimiter.clearPlayer(userId: number)
	playerBuckets[userId] = nil
end

return table.freeze(RateLimiter)