--!strict
--[[
	GameStateService.luau  (server service)

	Owns the authoritative shared game state on the server:
	  1. Tracks the current GamePhase and enforces valid phase transitions.
	  2. Tracks a monotonically increasing revision number (+1 per logical change).
	  3. Builds sanitized PUBLIC StateSnapshot tables using an explicit whitelist
	     so server-only secrets (such as Actual Balance in Stage 3+) can never leak.
	  4. Sends snapshots ONLY to players who are both admitted AND clientReady.
	  5. Connects to PlayerService hooks so existing players, late joiners, and
	     reconnecting players stay synchronized automatically.

	FUTURE MILESTONE HANDOFF (1E / Stage 7):
	  Call GameStateService.setTransitionGuard(fn) to add schedule rules such as
	  preventing FinalAudit from starting before Saturday ends.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Types = require(ReplicatedStorage.Shared.Types)
local Logger = require(script.Parent.Parent.Util.Logger)
local PlayerService = require(script.Parent.PlayerService)

local log = Logger.new("GameStateService")

export type TransitionGuard = (fromPhase: Types.GamePhase, toPhase: Types.GamePhase) -> (boolean, string?)

-- Structural phase transition whitelist.
-- Schedule-specific restrictions (such as Saturday-only FinalAudit) are added
-- in Milestone 1E via setTransitionGuard().
local ALLOWED_TRANSITIONS: { [Types.GamePhase]: { [Types.GamePhase]: boolean } } = table.freeze({
	Lobby = table.freeze({
		Countdown = true,
	}),
	Countdown = table.freeze({
		Lobby = true,
		Workday = true,
	}),
	Workday = table.freeze({
		DayEnd = true,
		FinalAudit = true,
		Lobby = true,
	}),
	DayEnd = table.freeze({
		Workday = true,
		FinalAudit = true,
		Lobby = true,
	}),
	FinalAudit = table.freeze({
		WeekComplete = true,
		Lobby = true,
	}),
	WeekComplete = table.freeze({
		Lobby = true,
	}),
})

local started = false
local stateSnapshotRemote: RemoteEvent? = nil
local currentPhase: Types.GamePhase = Types.Phases.LOBBY
local revision = 0
local transitionGuard: TransitionGuard? = nil

local GameStateService = {}

-- Whitelist-only snapshot builder.
-- Always constructs a brand-new table containing ONLY approved public fields.
local function buildPublicSnapshot(): Types.StateSnapshot
	local admittedRecords = PlayerService.getAdmittedPlayers()
	local publicPlayers: { Types.PublicPlayerInfo } = {}

	for _, record in admittedRecords do
		table.insert(publicPlayers, {
			userId = record.userId,
			name = record.name,
			displayName = record.displayName,
			clientReady = record.clientReady,
		})
	end

	-- Keep roster ordering consistent across all clients.
	table.sort(publicPlayers, function(a: Types.PublicPlayerInfo, b: Types.PublicPlayerInfo): boolean
		return a.userId < b.userId
	end)

	return {
		revision = revision,
		phase = currentPhase,
		maxPlayers = Config.MAX_PLAYERS,
		playerCount = #publicPlayers,
		players = publicPlayers,
		allowLateJoin = Config.ALLOW_LATE_JOIN,
	}
end

-- Strict delivery guard: never send a snapshot unless the player is connected,
-- admitted by PlayerService, AND has completed ClientReady.
local function sendSnapshotToPlayer(player: Player, snapshot: Types.StateSnapshot): boolean
	if stateSnapshotRemote == nil then
		return false
	end

	if player.Parent ~= Players then
		return false
	end

	if not PlayerService.isAdmitted(player) or not PlayerService.isClientReady(player) then
		return false
	end

	stateSnapshotRemote:FireClient(player, snapshot)
	return true
end

local function broadcastSnapshot(snapshot: Types.StateSnapshot): number
	local recipientCount = 0

	for _, player in Players:GetPlayers() do
		if sendSnapshotToPlayer(player, snapshot) then
			recipientCount += 1
		end
	end

	return recipientCount
end

-- Increments revision by exactly +1 for one logical shared-state change and
-- broadcasts the resulting public snapshot to all admitted & ready players.
local function commitStateChange(reason: string)
	revision += 1
	local snapshot = buildPublicSnapshot()
	local recipients = broadcastSnapshot(snapshot)

	log.debug(
		"State rev %d (%s): phase=%s, players=%d/%d, sentTo=%d ready client(s).",
		snapshot.revision,
		reason,
		snapshot.phase,
		snapshot.playerCount,
		snapshot.maxPlayers,
		recipients
	)
end

local function isValidPhase(value: unknown): boolean
	return type(value) == "string" and Types.ValidPhases[value] == true
end

function GameStateService.getPhase(): Types.GamePhase
	return currentPhase
end

function GameStateService.getRevision(): number
	return revision
end

function GameStateService.isMatchInProgress(): boolean
	return currentPhase ~= Types.Phases.LOBBY
end

function GameStateService.getPublicSnapshot(): Types.StateSnapshot
	return buildPublicSnapshot()
end

function GameStateService.canTransitionTo(nextPhase: Types.GamePhase): boolean
	if not isValidPhase(nextPhase) then
		return false
	end

	if nextPhase == currentPhase then
		return false
	end

	local allowedForCurrent = ALLOWED_TRANSITIONS[currentPhase]
	return allowedForCurrent ~= nil and allowedForCurrent[nextPhase] == true
end

--[[
	GameStateService.setTransitionGuard(guard?)
	Optional server-only hook for Milestone 1E+ (e.g. blocking FinalAudit before
	Saturday ends). Returning false or raising an error fails closed and blocks
	the phase transition.
]]
function GameStateService.setTransitionGuard(guard: TransitionGuard?)
	transitionGuard = guard
end

--[[
	GameStateService.setPhase(nextPhase, reason?) -> (boolean, string?)
	Validates and applies an authoritative phase change on the server.
	Returns (true, nil) on success or (false, errorReason) if rejected.
]]
function GameStateService.setPhase(nextPhase: Types.GamePhase, reason: string?): (boolean, string?)
	if not started then
		local message = "GameStateService has not been started yet"
		log.error("Rejected phase change: %s.", message)
		return false, message
	end

	if not isValidPhase(nextPhase) then
		local message = "Unknown game phase '" .. tostring(nextPhase) .. "'"
		log.warn("Rejected phase change: %s.", message)
		return false, message
	end

	if not GameStateService.canTransitionTo(nextPhase) then
		local message = string.format("Transition %s -> %s is not allowed", currentPhase, nextPhase)
		log.warn("Rejected phase change: %s.", message)
		return false, message
	end

	-- Optional schedule/rule guard (fail-closed if it errors or returns non-boolean).
	if transitionGuard ~= nil then
		local ok, allowed, guardReason = pcall(transitionGuard, currentPhase, nextPhase)
		if not ok then
			local message = "Transition guard errored (fail-closed): " .. tostring(allowed)
			log.error("Rejected phase change %s -> %s: %s", currentPhase, nextPhase, message)
			return false, message
		end

		if type(allowed) ~= "boolean" then
			local message = "Transition guard returned non-boolean (fail-closed)"
			log.error("Rejected phase change %s -> %s: %s", currentPhase, nextPhase, message)
			return false, message
		end

		if not allowed then
			local message = if type(guardReason) == "string" and guardReason ~= ""
				then guardReason
				else "Blocked by transition guard"
			log.warn("Rejected phase change %s -> %s: %s", currentPhase, nextPhase, message)
			return false, message
		end
	end

	local previousPhase = currentPhase
	currentPhase = nextPhase

	local changeReason = if type(reason) == "string" and reason ~= ""
		then reason
		else string.format("phase %s -> %s", previousPhase, nextPhase)

	log.info("Phase changed: %s -> %s (%s).", previousPhase, nextPhase, changeReason)
	commitStateChange(changeReason)

	return true, nil
end

--[[
	GameStateService.start(remotes)
	Called once by init.server.luau BEFORE PlayerService.start(remotes) so the
	join gate and player hooks are wired before any players are evaluated.
]]
function GameStateService.start(remotes: { [string]: RemoteEvent })
	if started then
		error("GameStateService.start() has already been called", 0)
	end

	if type(remotes) ~= "table" then
		error("GameStateService.start() requires the remotes table returned by Remotes.createAll()", 0)
	end

	local snapshotEvent = remotes[Remotes.Names.STATE_SNAPSHOT]
	if typeof(snapshotEvent) ~= "Instance" or not snapshotEvent:IsA("RemoteEvent") then
		error("GameStateService requires the '" .. Remotes.Names.STATE_SNAPSHOT .. "' RemoteEvent", 0)
	end

	started = true
	stateSnapshotRemote = snapshotEvent

	-- 1. Register join gate for ALLOW_LATE_JOIN foundation.
	PlayerService.setJoinGate(GameStateService.isMatchInProgress)

	-- 2. When a player is admitted, notify already-ready players immediately.
	--    (The newcomer is not clientReady yet, so they do not receive a snapshot yet.)
	PlayerService.onPlayerAdmitted(function(player: Player)
		commitStateChange("player admitted: " .. player.Name)
	end)

	-- 3. When a player finishes ClientReady (initial join, late join, or reconnect),
	--    broadcast the latest snapshot to them and all other ready players.
	PlayerService.onClientReady(function(player: Player)
		commitStateChange("client ready: " .. player.Name)
	end)

	-- 4. When an admitted player leaves, reset to Lobby if the office is now empty,
	--    then commit one atomic state update (+1 revision) for remaining ready players.
	PlayerService.onPlayerRemoved(function(player: Player)
		local reason = "player removed: " .. player.Name

		if PlayerService.getAdmittedCount() == 0 and currentPhase ~= Types.Phases.LOBBY then
			local previousPhase = currentPhase
			currentPhase = Types.Phases.LOBBY
			log.info("Office is empty; phase automatically reset from %s to Lobby.", previousPhase)
			reason = reason .. " + empty-office reset to Lobby"
		end

		commitStateChange(reason)
	end)

	log.info("GameStateService started (initial phase=%s, revision=%d).", currentPhase, revision)
end

return table.freeze(GameStateService)