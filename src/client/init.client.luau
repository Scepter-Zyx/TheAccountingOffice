--!strict
--[[
	init.client.luau  (client bootstrap)

	Runs once on each player's computer when they join the game.
	Milestone 1C responsibilities:
	  1. Wait (with a time limit) for Shared modules (Config, Remotes, Types).
	  2. Connect Notice AND StateSnapshot listeners BEFORE sending ClientReady.
	  3. Validate every incoming StateSnapshot strictly; ignore malformed,
	     duplicate, or outdated snapshots without overwriting the last valid state.
	  4. Store the latest valid snapshot as a frozen, read-only client mirror.
	     (The client is NEVER authoritative over game state.)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local SHARED_TIMEOUT_SECONDS = 10
local REMOTE_TIMEOUT_SECONDS = 10
local MAX_PLAYER_NAME_LENGTH = 64

local function logInfo(message: string)
	print("[AccountingOffice][Client] " .. message)
end

local function logWarn(message: string)
	warn("[AccountingOffice][Client][WARN] " .. message)
end

local function isFiniteWholeNumber(value: unknown): boolean
	return type(value) == "number"
		and value == value
		and value ~= math.huge
		and value ~= -math.huge
		and value % 1 == 0
end

local function isValidPlayerName(value: unknown): boolean
	return type(value) == "string"
		and #value >= 1
		and #value <= MAX_PLAYER_NAME_LENGTH
		and string.match(value, "%S") ~= nil
end

logInfo("Client starting (milestone 1C)...")

-- Bounded waits so the client never hangs forever if Rojo is not synced.
local sharedFolder = ReplicatedStorage:WaitForChild("Shared", SHARED_TIMEOUT_SECONDS)
if sharedFolder == nil then
	logWarn("Timed out waiting for ReplicatedStorage.Shared. Is Rojo connected?")
	return
end

local configModule = sharedFolder:WaitForChild("Config", SHARED_TIMEOUT_SECONDS)
local remotesModule = sharedFolder:WaitForChild("Remotes", SHARED_TIMEOUT_SECONDS)
local typesModule = sharedFolder:WaitForChild("Types", SHARED_TIMEOUT_SECONDS)

if
	configModule == nil
	or not configModule:IsA("ModuleScript")
	or remotesModule == nil
	or not remotesModule:IsA("ModuleScript")
	or typesModule == nil
	or not typesModule:IsA("ModuleScript")
then
	logWarn("Required Shared modules (Config, Remotes, Types) were not found in time.")
	return
end

local Config = require(ReplicatedStorage.Shared.Config)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Types = require(ReplicatedStorage.Shared.Types)

local noticeRemote = Remotes.get(Remotes.Names.NOTICE, REMOTE_TIMEOUT_SECONDS)
local stateSnapshotRemote = Remotes.get(Remotes.Names.STATE_SNAPSHOT, REMOTE_TIMEOUT_SECONDS)
local clientReadyRemote = Remotes.get(Remotes.Names.CLIENT_READY, REMOTE_TIMEOUT_SECONDS)

if noticeRemote == nil or stateSnapshotRemote == nil or clientReadyRemote == nil then
	logWarn("Required RemoteEvents did not appear in time. Handshake aborted.")
	return
end

-- Read-only client cache of the last valid server snapshot.
local latestSnapshot: Types.StateSnapshot? = nil
local lastRevision = 0

local function validateAndFreezeSnapshot(payload: unknown): (Types.StateSnapshot?, string?)
	if type(payload) ~= "table" then
		return nil, "payload is not a table"
	end

	local data = payload :: { [string]: unknown }

	if not isFiniteWholeNumber(data.revision) or (data.revision :: number) < 1 then
		return nil, "revision must be a positive whole number"
	end
	local revision = data.revision :: number

	if type(data.phase) ~= "string" or Types.ValidPhases[data.phase] ~= true then
		return nil, "phase is missing or unknown"
	end
	local phase = data.phase :: Types.GamePhase

	if
		not isFiniteWholeNumber(data.maxPlayers)
		or (data.maxPlayers :: number) < 1
		or (data.maxPlayers :: number) > Config.MAX_PLAYERS
	then
		return nil, "maxPlayers is out of valid range"
	end
	local maxPlayers = data.maxPlayers :: number

	if type(data.allowLateJoin) ~= "boolean" then
		return nil, "allowLateJoin must be a boolean"
	end
	local allowLateJoin = data.allowLateJoin :: boolean

	if not isFiniteWholeNumber(data.playerCount) or (data.playerCount :: number) < 0 then
		return nil, "playerCount must be a whole number >= 0"
	end
	local playerCount = data.playerCount :: number

	if playerCount > maxPlayers then
		return nil, "playerCount exceeds maxPlayers"
	end

	if type(data.players) ~= "table" then
		return nil, "players must be a list"
	end

	local rawPlayers = data.players :: { [any]: unknown }

	-- Verify players is a plain sequential list 1..#rawPlayers with no gaps or extra keys.
	local keyCount = 0
	for key in pairs(rawPlayers) do
		if not isFiniteWholeNumber(key) or (key :: number) < 1 then
			return nil, "players contains a non-sequential key"
		end
		keyCount += 1
	end

	local listLength = #rawPlayers
	if keyCount ~= listLength then
		return nil, "players list contains gaps"
	end

	if listLength ~= playerCount then
		return nil, "playerCount does not match players list length"
	end

	local seenUserIds: { [number]: boolean } = {}
	local cleanPlayers: { Types.PublicPlayerInfo } = {}

	for index = 1, listLength do
		local entry = rawPlayers[index]
		if type(entry) ~= "table" then
			return nil, "player entry #" .. tostring(index) .. " is not a table"
		end

		local playerTable = entry :: { [string]: unknown }

		-- Non-zero whole number allows both live UserIds (> 0) and Studio test clients (< 0).
		if not isFiniteWholeNumber(playerTable.userId) or (playerTable.userId :: number) == 0 then
			return nil, "player entry #" .. tostring(index) .. " has invalid userId"
		end
		local userId = playerTable.userId :: number

		if seenUserIds[userId] then
			return nil, "duplicate userId " .. tostring(userId) .. " in players list"
		end
		seenUserIds[userId] = true

		if not isValidPlayerName(playerTable.name) then
			return nil, "player entry #" .. tostring(index) .. " has invalid name"
		end

		if not isValidPlayerName(playerTable.displayName) then
			return nil, "player entry #" .. tostring(index) .. " has invalid displayName"
		end

		if type(playerTable.clientReady) ~= "boolean" then
			return nil, "player entry #" .. tostring(index) .. " has non-boolean clientReady"
		end

		local cleanEntry: Types.PublicPlayerInfo = table.freeze({
			userId = userId,
			name = playerTable.name :: string,
			displayName = playerTable.displayName :: string,
			clientReady = playerTable.clientReady :: boolean,
		})
		table.insert(cleanPlayers, cleanEntry)
	end

	local cleanSnapshot: Types.StateSnapshot = table.freeze({
		revision = revision,
		phase = phase,
		maxPlayers = maxPlayers,
		playerCount = playerCount,
		players = table.freeze(cleanPlayers),
		allowLateJoin = allowLateJoin,
	})

	return cleanSnapshot, nil
end

-- Connect Notice listener BEFORE sending ClientReady.
noticeRemote.OnClientEvent:Connect(function(payload: unknown)
	if type(payload) ~= "table" then
		logWarn("Received malformed Notice payload from server.")
		return
	end

	local data = payload :: { [string]: unknown }
	local message = data.message
	local level = data.level

	if type(message) ~= "string" then
		logWarn("Received Notice with missing message text.")
		return
	end

	if level == "warn" then
		warn("[AccountingOffice][Notice][WARN] " .. message)
	elseif level == "error" then
		warn("[AccountingOffice][Notice][ERROR] " .. message)
	else
		print("[AccountingOffice][Notice] " .. message)
	end
end)

-- Connect StateSnapshot listener BEFORE sending ClientReady.
stateSnapshotRemote.OnClientEvent:Connect(function(payload: unknown)
	local snapshot, validationError = validateAndFreezeSnapshot(payload)
	if snapshot == nil then
		logWarn("Ignored invalid StateSnapshot (" .. tostring(validationError) .. "). Keeping last valid state.")
		return
	end

	if snapshot.revision <= lastRevision then
		logWarn(
			string.format(
				"Ignored duplicate/outdated StateSnapshot (rev %d <= current rev %d).",
				snapshot.revision,
				lastRevision
			)
		)
		return
	end

	local isInitial = (latestSnapshot == nil)
	latestSnapshot = snapshot
	lastRevision = snapshot.revision

	local readyCount = 0
	for _, playerInfo in snapshot.players do
		if playerInfo.clientReady then
			readyCount += 1
		end
	end

	local label = if isInitial then "Initial StateSnapshot" else "Updated StateSnapshot"
	logInfo(
		string.format(
			"%s received: rev=%d, phase=%s, players=%d/%d (ready=%d).",
			label,
			snapshot.revision,
			snapshot.phase,
			snapshot.playerCount,
			snapshot.maxPlayers,
			readyCount
		)
	)
end)

logInfo("Sending ClientReady to server...")
clientReadyRemote:FireServer()